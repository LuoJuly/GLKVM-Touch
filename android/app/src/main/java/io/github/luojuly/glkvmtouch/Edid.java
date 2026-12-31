package io.github.luojuly.glkvmtouch;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

import static io.github.luojuly.glkvmtouch.DeviceClient.Api;
import static io.github.luojuly.glkvmtouch.DeviceClient.Failure;

final class Edid {
    interface Backup {
        String previous();
        boolean save(String value);
    }

    static final class Preset {
        final String title, code, size;
        Preset(String name, String code) {
            this.code = code;
            size = resolution(code);
            String clean = name.replaceAll("[\\p{Cc}\\p{Cf}]", "").trim();
            if (clean.length() > 80) clean = clean.substring(0, 80);
            title = clean.isEmpty() ? size : clean.contains(size) ? clean : size + " · " + clean;
        }
    }

    final String current, model;
    final List<Preset> options;
    private final boolean cometQ;

    Edid(String raw, String model, List<Preset> options) throws Failure {
        current = raw != null && raw.trim().isEmpty() ? "" : normalize(raw);
        if (current == null) throw new Failure("当前 EDID 校验失败，已禁止写入。");
        this.model = model;
        this.options = options;
        cometQ = model.toLowerCase(Locale.ROOT).replaceAll("[^a-z0-9]", "").matches("rmq1|glrmq1|cometq");
    }

    static String normalize(String raw) {
        if (raw == null || raw.length() > 4096) return null;
        String code = raw.replaceAll("\\s+", "");
        if ((code.length() != 256 && code.length() != 512) || !code.matches("[a-fA-F0-9]+")) return null;
        code = code.toUpperCase(Locale.ROOT);
        if (!code.startsWith("00FFFFFFFFFFFF00") || octet(code, 126) != code.length()/256-1) return null;
        for (int start = 0; start < code.length()/2; start += 128) {
            int sum = 0;
            for (int i = start; i < start+128; i++) sum += octet(code, i);
            if (sum % 256 != 0) return null;
        }
        return code;
    }

    private static int octet(String code, int offset) {
        return Integer.parseInt(code.substring(offset*2, offset*2+2), 16);
    }

    static String resolution(String code) {
        if (code == null || code.isEmpty()) return "出厂配置";
        for (int i = 54; i <= 108; i += 18) {
            if ((octet(code, i) | octet(code, i+1)) == 0) continue;
            int w = octet(code, i+2) | (octet(code, i+4) & 0xf0) << 4;
            int h = octet(code, i+5) | (octet(code, i+7) & 0xf0) << 4;
            if (w >= 320 && h >= 200) return w + "×" + h;
        }
        return "未标注分辨率";
    }

    private static void add(Map<String, Preset> all, String name, String raw) {
        String code = normalize(raw);
        if (code != null && !all.containsKey(code)) all.put(code, new Preset(name, code));
    }

    static void local(Map<String, Preset> all, InputStream catalog) throws IOException {
        try (BufferedReader in = new BufferedReader(new InputStreamReader(catalog, StandardCharsets.UTF_8))) {
            String line;
            while ((line = in.readLine()) != null) {
                String[] parts = line.split("\t");
                if (parts.length != 4) throw new Failure("本地显示预设文件不完整。");
                String code = normalize(parts[3]);
                if (code == null || !resolution(code).equals(parts[0])) throw new Failure("本地显示预设校验失败。");
                String hz = parts[1].equals("120") ? "可选 120" : parts[1];
                add(all, parts[0] + " · " + hz + " Hz · " + parts[2], code);
            }
        }
    }

    private static String first(JSONObject record, String... keys) {
        for (String key : keys) {
            Object value = record.opt(key);
            if (value instanceof String && !((String) value).trim().isEmpty()) return (String) value;
        }
        return "";
    }

    private static void deviceEntry(Map<String, Preset> all, String fallback, Object value) {
        if (value instanceof String) add(all, fallback, (String) value);
        if (value instanceof JSONObject) {
            JSONObject entry = (JSONObject) value;
            String name = first(entry, "name", "label", "title", "model");
            add(all, name.isEmpty() ? fallback : name, first(entry, "edid", "value", "data"));
        }
    }

    static void device(Map<String, Preset> all, Object raw) {
        if (raw instanceof JSONObject) {
            JSONObject map = (JSONObject) raw;
            for (String key : new String[]{"edid_list","edids","list","items","presets"}) {
                if (map.optJSONArray(key) != null) {
                    device(all, map.optJSONArray(key));
                    return;
                }
            }
            if (!first(map, "edid", "value", "data").isEmpty()) {
                deviceEntry(all, "设备预设", map);
                return;
            }
            Iterator<String> keys = map.keys();
            while (keys.hasNext() && all.size() < 256) {
                String key = keys.next();
                if (!key.matches("ok|error|error_msg")) deviceEntry(all, key, map.opt(key));
            }
        } else if (raw instanceof JSONArray) {
            JSONArray list = (JSONArray) raw;
            for (int i = 0; i < list.length() && all.size() < 256; i++) deviceEntry(all, "设备预设", list.opt(i));
        }
    }

    boolean allowed(Preset preset) {
        return !preset.code.equals(current) && !(cometQ && preset.size.equals("3840×2160"));
    }

    private static String readCurrent(DeviceClient client) throws IOException {
        Object raw = client.info(Api.EDID).opt("edid");
        if (!(raw instanceof String)) throw new Failure("设备未提供当前 EDID。");
        return (String) raw;
    }

    private static String readModel(DeviceClient client) throws IOException {
        try { return first(client.info(Api.MODEL), "model"); }
        catch (Failure e) { if (e.expired) throw e; return ""; }
    }

    static Edid read(DeviceClient client, List<Preset> builtIn) throws IOException {
        String current = readCurrent(client);
        String model = readModel(client);
        Map<String, Preset> all = new LinkedHashMap<>();
        try { device(all, client.call(Api.PRESETS)); }
        catch (Failure failure) { if (failure.expired) throw failure; }
        for (Preset preset : builtIn) all.putIfAbsent(preset.code, preset);
        return new Edid(current, model, new ArrayList<>(all.values()));
    }

    void apply(DeviceClient client, Preset choice, Backup backup, boolean restoring) throws IOException {
        if (!allowed(choice) || !choice.code.equals(normalize(choice.code))) throw new Failure("当前配置不可应用。");
        String freshModel = readModel(client);
        Edid fresh = new Edid(readCurrent(client), freshModel, options);
        String previous = backup.previous();
        if (!model.equals(freshModel) || !current.equals(fresh.current) || !fresh.allowed(choice)
                || (restoring && !choice.code.equals(previous)))
            throw new Failure("设备状态已变化，请重新读取后确认。");
        if (!current.isEmpty() && !backup.save(current)) throw new Failure("无法保存上次配置，已停止写入。");
        try {
            client.writeEdid(choice.code);
            for (int delay : new int[]{450,400,500}) {
                try { Thread.sleep(delay); }
                catch (InterruptedException stop) { Thread.currentThread().interrupt(); throw new IOException(); }
                if (choice.code.equals(normalize(readCurrent(client)))) return;
            }
        } catch (IOException e) {
            if (!client.authenticated() || Thread.currentThread().isInterrupted()) throw e;
            // A lost response may still mean the write succeeded. Verify, never repeat the POST.
        }
        String after = normalize(readCurrent(client));
        if (choice.code.equals(after)) return;
        if (current.equals(after) && previous != null && current.equals(backup.previous())) backup.save(previous);
        throw new Failure("回读未确认新配置，请刷新检查。");
    }
}

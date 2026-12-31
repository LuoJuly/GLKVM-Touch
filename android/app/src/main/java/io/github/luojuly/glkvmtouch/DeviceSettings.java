package io.github.luojuly.glkvmtouch;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.IOException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import static io.github.luojuly.glkvmtouch.DeviceClient.Api;
import static io.github.luojuly.glkvmtouch.DeviceClient.Failure;

/** Expose only capabilities actually reported by the selected device. */
final class DeviceSettings {
    static final class Mouse {
        final String active;
        final String absolute, relative;
        final Boolean jiggler;
        Mouse(JSONObject hid) {
            JSONObject mouse = hid.optJSONObject("mouse");
            JSONObject outputs = mouse == null ? null : mouse.optJSONObject("outputs");
            active = outputs == null ? "" : outputs.optString("active", "");
            JSONArray options = outputs == null ? null : outputs.optJSONArray("available");
            absolute = find(options, "usb", "absolute");
            relative = find(options, "usb_rel", "relative");
            JSONObject mover = hid.optJSONObject("jiggler");
            jiggler = mover != null && Boolean.TRUE.equals(mover.opt("enabled")) && mover.opt("active") instanceof Boolean
                    ? (Boolean) mover.opt("active") : null;
        }

        private static String find(JSONArray options, String... names) {
            if (options != null) for (String name : names) for (int i = 0; i < options.length(); i++)
                if (name.equals(options.opt(i))) return name;
            return null;
        }

        void change(DeviceClient client, String output) throws IOException {
            Mouse fresh = new Mouse(client.info(Api.HID));
            if (output == null || !active.equals(fresh.active) ||
                    (!output.equals(fresh.absolute) && !output.equals(fresh.relative))) throw changed();
            client.call(Api.MOUSE, "mouse_output", output);
            if (!new Mouse(client.info(Api.HID)).active.equals(output)) throw unconfirmed();
        }

        void toggleJiggler(DeviceClient client) throws IOException {
            if (jiggler == null || !jiggler.equals(new Mouse(client.info(Api.HID)).jiggler)) throw changed();
            client.call(Api.MOUSE, "jiggler", jiggler ? "0" : "1");
            if (!Boolean.valueOf(!jiggler).equals(new Mouse(client.info(Api.HID)).jiggler)) throw unconfirmed();
        }
    }

    static final class Range {
        final int min, max;
        Range(int min, int max) { this.min = min; this.max = max; }
        int clamp(int value) { return Math.max(min, Math.min(max, value)); }
        static Range from(JSONObject limits, String key) {
            JSONObject range = limits.optJSONObject(key);
            if (range == null) return null;
            int min = range.optInt("min", -1), max = range.optInt("max", -1);
            return min >= 0 && min < max ? new Range(min, max) : null;
        }
    }

    static final class Stream {
        final List<String> resolutions = new ArrayList<>();
        final Map<String,String> current = new LinkedHashMap<>();
        final Range fps, bitrate;

        Stream(JSONObject state) throws Failure {
            JSONObject features = state.optJSONObject("features"), limits = state.optJSONObject("limits"),
                    params = state.optJSONObject("params");
            if (features == null || limits == null || params == null) throw new Failure("设备未提供编码参数。");
            JSONArray sizes = limits.optJSONArray("available_resolutions");
            if (features.optBoolean("resolution") && sizes != null && params.opt("resolution") instanceof String) {
                for (int i = 0; i < sizes.length(); i++) {
                    String value = sizes.optString(i);
                    if (value.matches("[0-9]{2,5}[xX][0-9]{2,5}") && !resolutions.contains(value)) resolutions.add(value);
                }
                if (!resolutions.isEmpty()) current.put("resolution", params.optString("resolution"));
            }
            fps = params.optInt("desired_fps", -1) >= 0 ? Range.from(limits, "desired_fps") : null;
            bitrate = features.optBoolean("h264") && params.optInt("h264_bitrate", -1) >= 0
                    ? Range.from(limits, "h264_bitrate") : null;
            if (fps != null) current.put("desired_fps", Integer.toString(params.optInt("desired_fps")));
            if (bitrate != null) current.put("h264_bitrate", Integer.toString(params.optInt("h264_bitrate")));
            if (features.optBoolean("venc_mode") && params.optString("venc_mode").matches("smart|normal"))
                current.put("venc_mode", params.optString("venc_mode"));
            if (features.optBoolean("zero_delay") && params.opt("zero_delay") instanceof Boolean)
                current.put("zero_delay", params.optString("zero_delay"));
        }

        private boolean allowed(String key, String value) {
            if (!current.containsKey(key) || value == null) return false;
            switch (key) {
                case "resolution": return resolutions.contains(value);
                case "venc_mode": return value.matches("smart|normal");
                case "zero_delay": return value.matches("true|false");
                case "desired_fps":
                case "h264_bitrate":
                    Range range = key.equals("desired_fps") ? fps : bitrate;
                    if (range == null || !value.matches("0|[1-9][0-9]{0,8}")) return false;
                    int n = Integer.parseInt(value);
                    return range.clamp(n) == n;
                default: return false;
            }
        }

        Map<String,String> changes(Map<String,String> draft) throws Failure {
            Map<String,String> updates = new LinkedHashMap<>();
            for (Map.Entry<String,String> item : draft.entrySet()) {
                String key = item.getKey(), value = item.getValue();
                if (value != null && value.equals(current.get(key))) continue;
                if (!allowed(key, value)) throw new Failure("参数不在设备支持的范围内。");
                updates.put(key, value);
            }
            if (updates.isEmpty()) throw new Failure("参数没有变化。");
            return updates;
        }

        void apply(DeviceClient client, Map<String,String> draft) throws IOException {
            Map<String,String> delta = changes(draft);
            Stream fresh = new Stream(client.info(Api.STREAM));
            List<String> query = new ArrayList<>();
            for (Map.Entry<String,String> entry : delta.entrySet()) {
                String key = entry.getKey();
                if (!current.get(key).equals(fresh.current.get(key)) || !fresh.allowed(key, entry.getValue())) throw changed();
                query.add(key);
                query.add(entry.getValue());
            }
            client.call(Api.SET_STREAM, query.toArray(new String[0]));
            for (int wait : new int[]{300,350,450}) {
                try { Thread.sleep(wait); }
                catch (InterruptedException stop) { Thread.currentThread().interrupt(); throw new IOException(); }
                Stream actual = new Stream(client.info(Api.STREAM));
                if (actual.current.entrySet().containsAll(delta.entrySet())) return;
            }
            throw unconfirmed();
        }
    }

    static boolean privacy(JSONObject state) throws Failure {
        if (!Boolean.TRUE.equals(state.opt("success")) || !(state.opt("privacy_enable") instanceof Boolean))
            throw new Failure("设备未提供 HDMI 隐私设置。");
        return state.optBoolean("privacy_enable");
    }

    static void setPrivacy(DeviceClient client, boolean before) throws IOException {
        if (privacy(client.info(Api.PRIVACY)) != before) throw changed();
        boolean echoed = privacy(client.info(Api.SET_PRIVACY, "privacy_enable", Boolean.toString(!before)));
        if (echoed == before || privacy(client.info(Api.PRIVACY)) == before) throw unconfirmed();
    }

    static String mac(String raw) throws Failure {
        String address = raw.trim().replace('-', ':').toUpperCase(Locale.ROOT);
        if (!address.matches("([A-F0-9]{2}:){5}[A-F0-9]{2}")) throw new Failure("请检查 MAC 地址。");
        return address;
    }

    static boolean canPower(JSONObject state) {
        return Boolean.TRUE.equals(state.opt("enabled")) && !Boolean.TRUE.equals(state.opt("busy"));
    }

    static void power(DeviceClient client, String button) throws IOException {
        if (!button.matches("power|power_long|reset") || !canPower(client.info(Api.ATX))) throw changed();
        client.call(Api.POWER, "button", button);
    }

    private static Failure changed() { return new Failure("设备状态已变化，请刷新后再操作。"); }
    private static Failure unconfirmed() { return new Failure("设备未应用新参数，请重新读取。"); }
}

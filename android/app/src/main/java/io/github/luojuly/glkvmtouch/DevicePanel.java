package io.github.luojuly.glkvmtouch;

import android.app.AlertDialog;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.Spinner;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.Consumer;

import static io.github.luojuly.glkvmtouch.DeviceClient.Api;
import static io.github.luojuly.glkvmtouch.DeviceClient.Failure;
import static android.view.ViewGroup.LayoutParams.MATCH_PARENT;
import static android.view.ViewGroup.LayoutParams.WRAP_CONTENT;

/** A native, single-origin management session, independent of cookies in the web console. */
final class DevicePanel {
    private final MainActivity host;
    private final PageScope scope;
    private DeviceClient client;
    private DeviceVault vault;
    private final TextView identity;
    private CloudAccount cloud;
    private DeviceVault cloudStore;
    private android.content.SharedPreferences cloudPrefs;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final AlertDialog dialog;
    private final ScrollView scroll;
    private final LinearLayout body;
    private final TextView status;
    private final ProgressBar progress;
    private final Button back;
    private AlertDialog prompt;
    private boolean busy, closed;
    private boolean ownsClient;
    private final List<View> disabled = new ArrayList<>();

    DevicePanel(MainActivity host, PageScope scope, DeviceClient existing) {
        this.host = host;
        this.scope = scope;
        ownsClient = existing == null;
        client = ownsClient && scope.mode==PageScope.Mode.LOCAL ? new DeviceClient(scope) : existing;
        if(client!=null) vault = new DeviceVault(host, client.deviceKey);
        LinearLayout container = column();
        container.setPadding(host.dp(16), host.dp(12), host.dp(16), host.dp(12));
        container.setBackgroundColor(host.card);
        LinearLayout header = new LinearLayout(host);
        header.setGravity(Gravity.CENTER_VERTICAL);
        back = host.button("返回", host.ink, host.paper, this::menu);
        header.addView(back);
        identity = host.label(client==null?"国内云 · glkvm.cn":client.identity(), 14, host.ink, true);
        identity.setGravity(Gravity.CENTER);
        identity.setTextDirection(View.TEXT_DIRECTION_LTR);
        header.addView(identity, new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1));
        header.addView(host.button("关闭", host.ink, host.paper, this::close));
        container.addView(header);
        progress = new ProgressBar(host, null, android.R.attr.progressBarStyleHorizontal);
        progress.setIndeterminate(true);
        progress.setVisibility(View.INVISIBLE);
        container.addView(progress, MATCH_PARENT, host.dp(3));
        status = host.label("", 14, host.sub, false);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        status.setPadding(0, host.dp(6), 0, host.dp(6));
        container.addView(status, MATCH_PARENT, WRAP_CONTENT);
        scroll = new ScrollView(host);
        body = column();
        scroll.addView(body, MATCH_PARENT, WRAP_CONTENT);
        container.addView(scroll, new LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, 1));
        dialog = new AlertDialog.Builder(host).setView(container).create();
        dialog.setCanceledOnTouchOutside(false);
        dialog.setOnDismissListener(d -> close());
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
    }

    void show() {
        if (client==null) cloudLogin();
        else if (client.authenticated()) menu(); else login();
        dialog.show();
        dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
    }

    void close() {
        if (closed) return;
        closed = true;
        if (prompt != null) prompt.dismiss();
        worker.shutdownNow();
        if(client!=null)client.cancelTransfer();
        if (ownsClient && client!=null) client.close();
        if (cloud!=null) cloud.close();
        body.removeAllViews();
        dialog.dismiss();
        host.panelClosed(this);
    }

    private LinearLayout column() {
        LinearLayout view = new LinearLayout(host);
        view.setOrientation(LinearLayout.VERTICAL);
        return view;
    }

    private void add(View v) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT);
        lp.topMargin = host.dp(8);
        body.addView(v, lp);
    }

    private void page(String name, boolean canGoBack) {
        body.removeAllViews();
        status.setText("");
        status.setVisibility(View.GONE);
        back.setVisibility(canGoBack ? View.VISIBLE : View.GONE);
        add(host.label(name, 21, host.ink, true));
        scroll.scrollTo(0, 0);
    }

    private void note(String text) { add(host.label(text, 14, host.sub, false)); }

    private void message(String text) {
        status.setText(text);
        status.setVisibility(View.VISIBLE);
    }

    private Button action(String text, Runnable run) {
        Button b = host.button(text, host.ink, host.paper, () -> { if (!busy && !closed) run.run(); });
        add(b);
        return b;
    }

    private EditText input(String hint, int type) {
        EditText edit = new EditText(host);
        edit.setTextSize(16);
        edit.setTextColor(host.ink);
        edit.setHintTextColor(host.sub);
        edit.setHint(hint);
        edit.setSingleLine(true);
        edit.setInputType(type);
        edit.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        edit.setSaveEnabled(false);
        add(edit);
        return edit;
    }

    private void confirm(String title, String text, Runnable run) {
        if (busy || closed) return;
        prompt = new AlertDialog.Builder(host).setTitle(title).setMessage(text)
                .setNegativeButton("取消", null)
                .setPositiveButton("确认", (d,w) -> { if (!closed && !busy) run.run(); }).create();
        prompt.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        prompt.show();
    }

    @FunctionalInterface private interface Work<T> { T execute() throws Exception; }

    private void pending(boolean value) {
        busy = value;
        progress.setVisibility(value ? View.VISIBLE : View.INVISIBLE);
        back.setEnabled(!value);
        if (value) {
            for (int i = 0; i < body.getChildCount(); i++) {
                View child = body.getChildAt(i);
                if (child.isEnabled()) { disabled.add(child); child.setEnabled(false); }
            }
        } else {
            for (View child : disabled) child.setEnabled(true);
            disabled.clear();
        }
    }

    private <T> void run(String label, Work<T> task, Consumer<T> done) {
        if (busy || closed) return;
        pending(true);
        message(label);
        worker.execute(() -> {
            try {
                T value = task.execute();
                host.runOnUiThread(() -> {
                    if (closed) return;
                    pending(false);
                    status.setVisibility(View.GONE);
                    done.accept(value);
                });
            } catch (Exception | OutOfMemoryError error) {
                host.runOnUiThread(() -> {
                    if (closed) return;
                    pending(false);
                    if (error instanceof Failure && ((Failure) error).expired) {
                        if(client==null){cloudStore.forget();cloudLogin();}else login();
                    }
                    host.log.record(error instanceof javax.net.ssl.SSLException ? DiagnosticLog.Event.TLS : DiagnosticLog.Event.ERROR);
                    message(error instanceof OutOfMemoryError ? "内存不足，请尝试更小的文件。" :
                            error instanceof Failure ? error.getMessage() :
                            error instanceof javax.net.ssl.SSLException ? "证书或加密连接校验失败，请检查设备地址和证书。" :
                            "连接中断或请求超时。请检查网络，刷新设备状态后再操作。");
                });
            }
        });
    }

    private void cloudLogin() {
        if(cloud!=null) cloud.close();
        cloudPrefs=host.getSharedPreferences("china-cloud",0);
        String id=cloudPrefs.getString("id",null);
        if(id==null){
            id=java.util.UUID.randomUUID().toString().replace("-","");
            cloudPrefs.edit().putString("id",id).apply();
        }
        cloud=new CloudAccount(id,new okhttp3.OkHttpClient.Builder());
        cloudStore=new DeviceVault(host,"cn-account");
        page("国内云登录",false);
        if(cloudStore.hasPassword()){
            action("打开已登录的设备列表",()->run("正在验证…",()->{
                cloud.restore(cloudStore.password());
                return cloud.devices();
            },this::deviceList));
            action("清除云端登录",()->{cloudStore.forget();cloudLogin();});
        }
        EditText name=input("云账号",InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS);
        EditText password=input("云账号密码",InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD);
        CheckBox remember=new CheckBox(host);
        remember.setTextColor(host.ink);
        remember.setText("记住登录状态，不保存云账号密码");
        add(remember);
        action("登录国内云",()->{
            String user=name.getText().toString(),secret=password.getText().toString();
            password.getText().clear();
            boolean save=remember.isChecked();
            run("正在登录…",()->cloud.login(user,secret),ok->{
                if(ok){finishLogin(save);return;}
                page("两步验证",false);
                EditText otp=input("6 位验证码",InputType.TYPE_CLASS_NUMBER);
                action("验证",()->{
                    String value=otp.getText().toString().trim();
                    otp.getText().clear();
                    run("正在验证…",()->{cloud.otp(value);return true;},ignored->finishLogin(save));
                });
                action("返回登录",this::cloudLogin);
            });
        });
        action("使用云端网页",()->{close();host.retry(PageScope.cloud());});
    }

    private void finishLogin(boolean remember) {
        host.log.record(DiagnosticLog.Event.CLOUD);
        cloudStore.forget();
        run("正在获取设备…",()->{
            if(remember)cloudStore.remember(cloud.session());
            return cloud.devices();
        },this::deviceList);
    }

    private boolean favorite(CloudAccount.Device device){
        return cloudPrefs.getBoolean("fav:"+device.mac,false);
    }

    private void deviceList(List<CloudAccount.Device> devices) {
        page("云端设备",false);
        action("刷新列表",()->run("正在刷新…",cloud::devices,this::deviceList));
        if(devices.isEmpty())note("当前账号未绑定设备。");
        else note("点设备连接，长按收藏或取消收藏。");
        devices.sort(java.util.Comparator.comparing(this::favorite).reversed());
        for(CloudAccount.Device item:devices){
            Button row=action((favorite(item)?"★  ":"")+item.name+"\n"+item.model+"  "+item.status+"  "+item.mac,
                    ()->run("正在获取设备路由…",()->cloud.relay(item),relay->{
                        client=new DeviceClient(scope,relay,item.mac,new okhttp3.OkHttpClient.Builder());
                        vault=new DeviceVault(host,client.deviceKey);
                        identity.setText(String.join("\n",item.name,client.identity()));
                        login();
                    }));
            row.setOnLongClickListener(v->{
                if(!busy){cloudPrefs.edit().putBoolean("fav:"+item.mac,!favorite(item)).apply();deviceList(devices);}
                return true;
            });
        }
        action("退出云账号",()->{cloudStore.forget();cloudLogin();});
    }

    private void otherDevice(){
        client.close();client=null;vault=null;
        identity.setText(PageScope.CLOUD);
        page("云端设备",false);
        action("返回登录",this::cloudLogin);
        run("正在刷新…",cloud::devices,this::deviceList);
    }

    private void login() {
        page("设备管理", false);
        note("使用设备的 admin 密码登录。请核对上方地址。此连接与网页登录相互独立。");
        if(cloud!=null)action("选择其他设备",this::otherDevice);
        EditText password = input("设备管理员密码", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        CheckBox remember = new CheckBox(host);
        remember.setText("在本机记住密码");
        remember.setTextColor(host.ink);
        remember.setChecked(vault.hasPassword());
        add(remember);
        action("登录", () -> {
            String value = password.getText().toString();
            if (value.isEmpty()) { password.setError("请输入密码"); return; }
            boolean save = remember.isChecked();
            password.getText().clear();
            authenticate(value, save);
        });
        if (vault.hasPassword()) {
            action("使用已保存的密码登录", () -> authenticate(null, remember.isChecked()));
            action("移除已保存的密码", () -> { vault.forget(); login(); });
        }
    }

    private void authenticate(String entered, boolean save) {
        run("正在登录设备…", () -> {
            String secret = entered;
            if (secret == null) {
                try { secret = vault.password(); }
                catch (Exception error) { throw new Failure("无法读取已保存的密码，请手动输入。"); }
            }
            client.login(secret);
            if (Thread.currentThread().isInterrupted()) throw new IOException();
            if (!save) vault.forget();
            else if (entered != null) {
                try { vault.remember(secret); }
                catch (Exception error) { vault.forget(); return false; }
            }
            return true;
        }, saved -> {
            if(scope.mode==PageScope.Mode.LOCAL)host.rememberDevice(scope);
            host.log.record(DiagnosticLog.Event.LOGIN);
            menu();
            if (!saved) message("已登录，但无法在本机保存密码。");
        });
    }

    private void menu() {
        page("设备管理", false);
        if (ownsClient) action("打开远程桌面", () -> {
            if (host.openDesktop(scope,client)) {
                ownsClient=false;
                close();
            }
        });
        note("显示与画面");
        action("显示分辨率 · EDID", this::edid);
        action("视频编码与帧率", this::stream);
        action("本地 HDMI 输出", this::privacy);
        note("输入与设备");
        action("鼠标模式与防休眠", this::mouse);
        action("粘贴到电脑", this::type);
        action("文件传输与虚拟介质",this::media);
        action("网络唤醒与电源", this::power);
        if(cloud!=null)action("选择其他设备",this::otherDevice);
        if (vault.hasPassword()) action("移除已保存的密码", () -> { vault.forget(); menu(); });
        if (ownsClient) note("关闭面板后结束本次管理会话。");
    }

    private void write(Work<Void> operation, Runnable next) {
        run("正在提交，请稍候…", operation, unused -> {
            Toast.makeText(host, "设备已响应", Toast.LENGTH_SHORT).show();
            host.log.record(DiagnosticLog.Event.APPLY);
            next.run();
        });
    }

    private void edid() {
        run("正在读取显示配置…", () -> {
            Map<String,Edid.Preset> catalog = new LinkedHashMap<>();
            Edid.local(catalog, host.getAssets().open("display-presets.tsv"));
            return Edid.read(client, new ArrayList<>(catalog.values()));
        }, state -> {
            page("显示分辨率 · EDID", true);
            note("当前  " + Edid.resolution(state.current) + (state.model.isEmpty() ? "" : "   ·   " + state.model));
            note("修改电脑识别到的显示器参数。串流分辨率和帧率请在视频编码中调整。");
            String backup = vault.previous();
            if (backup != null && !state.current.isEmpty()) {
                Edid.Preset previous = new Edid.Preset("上次配置", backup);
                if (state.allowed(previous)) action("恢复上次配置  " + previous.size, () -> choose(state, previous, true));
            }
            action("输入自定义 EDID", () -> custom(state));
            action("重新读取", this::edid);
            note("设备与本地预设");
            for (Edid.Preset item : state.options) {
                boolean current = item.code.equals(state.current);
                String suffix = current ? "  ·  当前" : state.allowed(item) ? "" : "  ·  设备不支持";
                action(item.title + suffix, () -> choose(state, item, false)).setEnabled(state.allowed(item));
            }
        });
    }

    private void custom(Edid state) {
        page("自定义 EDID", true);
        note("粘贴 128 或 256 字节的十六进制数据。会验证标头、扩展块数量及每个块的校验和。");
        EditText input = input("十六进制 EDID", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        input.setSingleLine(false);
        input.setMaxLines(6);
        action("检查并预览", () -> {
            String code = Edid.normalize(input.getText().toString());
            if (code == null) { input.setError("无效的 EDID"); return; }
            choose(state, new Edid.Preset("自定义配置", code), false);
        });
    }

    private void choose(Edid state, Edid.Preset item, boolean restoring) {
        if (!state.allowed(item)) { message("配置与当前值相同，或设备不支持此分辨率。"); return; }
        String hint = state.current.isEmpty() ? "当前为出厂配置，设备未返回可备份的原始数据。" : "写入前会在本机备份当前配置。";
        if (item.size.equals("3840×2160")) hint += "\n请确认设备和连接线支持 4K。";
        if (item.title.contains("可选 120")) hint += "\n120 Hz 需要在电脑上另行选择。";
        if (item.code.length() == 256) hint += "\n此配置不含音频扩展，可能失去 HDMI 音频。";
        confirm(restoring ? "恢复上次显示配置？" : "写入显示配置？", item.title + "\n" + hint +
                "\n可能暂时黑屏，请先保存电脑上的工作。", () ->
                write(() -> { state.apply(client, item, vault, restoring); return null; }, this::edid));
    }

    private Spinner choices(String title, List<String> texts, int index) {
        note(title);
        Spinner control = new Spinner(host);
        control.setContentDescription(title);
        control.setMinimumHeight(host.dp(48));
        ArrayAdapter<String> adapter = new ArrayAdapter<>(host, android.R.layout.simple_spinner_item, texts);
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        control.setAdapter(adapter);
        control.setSelection(index);
        add(control);
        return control;
    }

    private EditText number(String name, DeviceSettings.Range range, String value) {
        if (range == null) return null;
        note(name + "   " + range.min + " – " + range.max);
        EditText input = input(name, InputType.TYPE_CLASS_NUMBER);
        input.setText(value);
        return input;
    }

    private void stream() {
        run("正在读取编码能力…", () -> new DeviceSettings.Stream(client.info(Api.STREAM)), state -> {
            page("视频编码与帧率", true);
            Map<String,String> current = state.current;
            if (current.isEmpty()) { note("设备没有提供可调的编码参数。"); return; }
            List<String> sizes = new ArrayList<>(state.resolutions);
            String size = current.get("resolution");
            if (size != null && !sizes.contains(size)) sizes.add(0, size);
            Spinner resolution = size == null ? null : choices("串流分辨率", sizes, sizes.indexOf(size));
            EditText fps = number("帧率 · fps", state.fps, current.get("desired_fps"));
            EditText bitrate = number("码率 · Kbps", state.bitrate, current.get("h264_bitrate"));
            if (fps != null || bitrate != null) {
                LinearLayout row = new LinearLayout(host);
                String[] names = {"省流","均衡","清晰"};
                int[] frames = {15,30,60}, rates = {1500,4000,8000};
                for (int i = 0; i < names.length; i++) {
                    int index = i;
                    row.addView(host.button(names[i], host.ink, host.paper, () -> {
                        if (busy) return;
                        if (fps != null) fps.setText(String.format(java.util.Locale.ROOT, "%d", state.fps.clamp(frames[index])));
                        if (bitrate != null) bitrate.setText(String.format(java.util.Locale.ROOT, "%d", state.bitrate.clamp(rates[index])));
                    }), new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1));
                }
                add(row);
            }
            Spinner mode = !current.containsKey("venc_mode") ? null : choices("编码模式",
                    Arrays.asList("智能","普通"), "smart".equals(current.get("venc_mode")) ? 0 : 1);
            Spinner delay = !current.containsKey("zero_delay") ? null : choices("最低延迟",
                    Arrays.asList("关闭","开启"), Boolean.parseBoolean(current.get("zero_delay")) ? 1 : 0);
            action("检查更改", () -> {
                Map<String,String> draft = new LinkedHashMap<>();
                if (resolution != null) draft.put("resolution", sizes.get(resolution.getSelectedItemPosition()));
                if (fps != null) draft.put("desired_fps", fps.getText().toString());
                if (bitrate != null) draft.put("h264_bitrate", bitrate.getText().toString());
                if (mode != null) draft.put("venc_mode", mode.getSelectedItemPosition() == 0 ? "smart" : "normal");
                if (delay != null) draft.put("zero_delay", Boolean.toString(delay.getSelectedItemPosition() == 1));
                try {
                    StringBuilder text = new StringBuilder("画面可能短暂中断。");
                    state.changes(draft).forEach((key,value) -> text.append("\n").append(streamLabel(key))
                            .append("  ").append(displayValue(current.get(key))).append(" → ").append(displayValue(value)));
                    confirm("应用编码参数？", text.toString(), () ->
                            write(() -> { state.apply(client, draft); return null; }, this::stream));
                } catch (Failure invalid) { message(invalid.getMessage()); }
            });
            action("重新读取", this::stream);
        });
    }

    private static String streamLabel(String key) {
        switch (key) {
            case "desired_fps": return "帧率";
            case "h264_bitrate": return "码率";
            case "venc_mode": return "编码模式";
            case "zero_delay": return "最低延迟";
            default: return "分辨率";
        }
    }

    private static String displayValue(String value) {
        switch (value) {
            case "true": return "开启";
            case "false": return "关闭";
            case "smart": return "智能";
            case "normal": return "普通";
            default: return value;
        }
    }

    private void privacy() {
        run("正在读取 HDMI 设置…", () -> DeviceSettings.privacy(client.info(Api.PRIVACY)), hidden -> {
            page("本地 HDMI 输出", true);
            note(hidden ? "隐私模式已开启，本地显示器不显示画面。" : "隐私模式已关闭，本地显示器可显示画面。");
            String title = hidden ? "恢复本地显示" : "隐藏本地画面";
            action(title, () -> confirm(title + "？", "此操作会改变被控电脑旁显示器的画面。",
                    () -> write(() -> { DeviceSettings.setPrivacy(client, hidden); return null; }, this::privacy)));
        });
    }

    private void mouse() {
        run("正在读取鼠标模式…", () -> new DeviceSettings.Mouse(client.info(Api.HID)), hid -> {
            page("鼠标模式与防休眠", true);
            note("这里修改设备发往电脑的鼠标信号。手机上的直接触摸与触控板可独立切换。");
            if (hid.absolute == null && hid.relative == null) note("设备未提供可切换的鼠标输出。");
            mouseChoice(hid, "绝对鼠标", hid.absolute);
            mouseChoice(hid, "相对鼠标", hid.relative);
            if (hid.jiggler != null) {
                String title = hid.jiggler ? "关闭鼠标防休眠" : "开启鼠标防休眠";
                action(title, () -> confirm(title + "？", "防休眠由设备定时模拟鼠标活动。",
                        () -> write(() -> { hid.toggleJiggler(client); return null; }, this::mouse)));
            }
            action("重新读取", this::mouse);
        });
    }

    private void mouseChoice(DeviceSettings.Mouse hid, String title, String value) {
        if (value == null) return;
        boolean current = value.equals(hid.active);
        action(title + (current ? "  ·  当前" : ""), () -> confirm("切换为" + title + "？",
                "切换期间 USB 输入可能暂时中断。", () ->
                        write(() -> { hid.change(client, value); return null; }, this::mouse))).setEnabled(!current);
    }

    void type() {
        if(!client.authenticated())return;
        page("粘贴到电脑", true);
        note("请先在电脑上选好输入位置。设备按美式键盘键入，不会按回车。支持 1–1024 个可打印 ASCII 字符。");
        EditText text = input("输入或在此长按粘贴", InputType.TYPE_CLASS_TEXT
                | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        text.setSingleLine(false);
        text.setMaxLines(8);
        text.requestFocus();
        text.post(()->host.getSystemService(android.view.inputmethod.InputMethodManager.class)
                .showSoftInput(text,android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT));
        var snippets=host.getSharedPreferences("keyboard-text",0);
        action("保存为常用文本",()->{
            String value=text.getText().toString();
            if(value.isEmpty()||value.length()>1024){text.setError("请输入 1–1024 个字符");return;}
            confirm("保存在本机？","常用文本明文保存在应用内，所有设备共享。请勿保存密码等敏感信息。",()->{
                if(snippets.getAll().size()>=20){message("最多保存 20 条常用文本。");return;}
                snippets.edit().putString(java.util.UUID.randomUUID().toString(),value).apply();
                type();
            });
        });
        var order=host.getSharedPreferences("keyboard-text-order",0);
        var keys=new ArrayList<>(Arrays.asList(order.getString("keys","").split(",")));
        keys.retainAll(snippets.getAll().keySet());
        for(String key:snippets.getAll().keySet())if(!keys.contains(key))keys.add(key);
        if(!keys.isEmpty())note("点常用文本填入，长按编辑、排序或移除。");
        keys.forEach(key->{
            String snippet=snippets.getString(key,"");
            Button b=action(snippet,()->text.setText(snippet));
            b.setMaxLines(2);
            b.setOnLongClickListener(v->{
                Dashboard menu=new Dashboard(host,"常用文本");
                menu.action("编辑",()->{
                    EditText field=new EditText(host);
                    field.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
                    field.setText(snippet);
                    AlertDialog editor=new AlertDialog.Builder(host).setTitle("编辑常用文本").setView(field)
                            .setNegativeButton("取消",null).setPositiveButton("保存",null).create();
                    editor.getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE);
                    editor.show();
                    editor.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(button->{
                        String value=field.getText().toString();
                        if(!value.matches("[ -~]{1,1024}")){field.setError("请输入 1–1024 个可打印 ASCII 字符");return;}
                        snippets.edit().putString(key,value).apply();editor.dismiss();type();
                    });
                });
                int i=keys.indexOf(key);
                for(int step:new int[]{-1,1})if(i+step>=0&&i+step<keys.size()){
                    menu.action(step<0?"上移":"下移",()->{
                        java.util.Collections.swap(keys,i,i+step);
                        order.edit().putString("keys",String.join(",",keys)).apply();type();
                    });
                }
                menu.action("移除",()->confirm("移除此条常用文本？","仅影响本机。",()->{snippets.edit().remove(key).apply();type();}));
                menu.show();
                return true;
            });
        });
        if(!keys.isEmpty())action("清空常用文本",()->confirm("清空所有常用文本？","所有设备共享的本机文本都会移除，快捷键页不受影响。",()->{
            snippets.edit().clear().apply();order.edit().clear().apply();type();
        }));
        action("发送到电脑", () -> {
            String value = text.getText().toString();
            if (value.length() > 1024 || !value.matches("[ -~]+")) {
                text.setError("请检查长度、非英文字符和换行。"); return;
            }
            confirm("键入 " + value.length() + " 个字符？", "请确认电脑上的输入位置和键盘布局。", () ->
                    write(() -> { client.type(value); return null; }, this::menu));
        });
        action("中文或多行文字 · 只读光盘",()->{
            String value=text.getText().toString();
            if(value.isEmpty()){text.setError("请输入文字");return;}
            attachTemporary(true,ignored->TransferDisk.iso("TEXT.TXT",("\ufeff"+value).getBytes(java.nio.charset.StandardCharsets.UTF_8)));
        });
        action("图片 · 只读光盘",this::imageDisc);
    }

    @FunctionalInterface private interface Maker {byte[] make(String name)throws Exception;}

    private java.util.function.LongConsumer counter(long total){
        long[] last={0};
        return count->{
            if(android.os.SystemClock.elapsedRealtime()-last[0]<200)return;
            last[0]=android.os.SystemClock.elapsedRealtime();
            host.runOnUiThread(()->{if(!closed&&busy)message("正在传输  "+(int)(100.0*count/total)+"% · 关闭面板可取消");});
        };
    }

    private void attachTemporary(boolean iso,Maker make){
        confirm(iso?"上传并挂载只读光盘？":"上传并挂载可写 U 盘？",
                "文件将留在设备存储中，使用后请先在电脑安全弹出，再断开并清理临时镜像。",()->{
            String name="Touch-"+java.util.UUID.randomUUID()+(iso?".iso":".img");
            run("正在创建镜像…",()->{
                byte[] bytes=make.make(name);
                try{
                    MediaDrive.upload(client,name,new java.io.ByteArrayInputStream(bytes),bytes.length,true,counter(bytes.length));
                }finally{
                    if(client.receipts.containsKey(name))receipts().edit().putLong(name,bytes.length).apply();
                }
                return true;
            },unused->media());
        });
    }

    private android.content.SharedPreferences receipts(){
        return host.getSharedPreferences("disks-"+android.net.Uri.encode(client.deviceKey),0);
    }

    private java.io.InputStream openFile(android.net.Uri uri)throws IOException{
        var in=host.getContentResolver().openInputStream(uri);
        if(in==null)throw new Failure("无法读取所选文件。");
        return in;
    }

    private void imageDisc(){
        host.document(this,null,"image/*",uri->attachTemporary(true,name->{
            var opts=new android.graphics.BitmapFactory.Options();
            opts.inJustDecodeBounds=true;
            try(var in=openFile(uri)){android.graphics.BitmapFactory.decodeStream(in,null,opts);}
            if(opts.outWidth<=0||opts.outHeight<=0||(long)opts.outHeight*opts.outWidth>16777216)
                throw new Failure("图片无效或超过 1600 万像素，请裁切后再试。");
            try(var in=openFile(uri)){
                var bmp=android.graphics.BitmapFactory.decodeStream(in);
                if(bmp==null)throw new Failure("无法打开所选图片。");
                var out=new java.io.ByteArrayOutputStream();
                try{bmp.compress(android.graphics.Bitmap.CompressFormat.PNG,100,out);}finally{bmp.recycle();}
                return TransferDisk.iso("IMAGE.PNG",out.toByteArray());
            }
        }));
    }

    private void pickFile(boolean usb){
        host.document(this,null,"*/*",uri->run("正在读取文件信息…",()->{
            try(var cursor=host.getContentResolver().query(uri,new String[]{"_display_name","_size"},null,null,null)){
                if(cursor==null||!cursor.moveToFirst()||cursor.isNull(1))throw new Failure("文件大小未知，请先保存到本机。");
                String name=cursor.getString(0);
                long size=cursor.getLong(1);
                if(!TransferDisk.valid(name)||size<=0||usb&&size>TransferDisk.LIMIT)
                    throw new Failure("文件名或大小不符合要求，临时 U 盘单文件上限 15 MiB。");
                return (Runnable)()->{
                    if(usb)attachTemporary(false,image->{
                        try(var in=openFile(uri)){
                            var out=new java.io.ByteArrayOutputStream((int)size);
                            MediaDrive.copy(in,out,size,ignored->{});
                            return TransferDisk.usb(TransferDisk.serial(image),name,out.toByteArray());
                        }
                    });
                    else confirm("上传镜像？",name+" · "+size+" 字节。不会覆盖同名文件。",()->
                        run("正在上传…",()->{
                            try(var in=openFile(uri)){MediaDrive.upload(client,name,in,size,false,counter(size));}
                            return true;
                        },unused->media()));
                };
            }
        },Runnable::run));
    }

    private void saveMedia(String name,byte[] data,long size){
        host.document(this,name.substring(name.lastIndexOf('/')+1),"application/octet-stream",uri->
            run("正在保存…",()->{
                if(data==null&&MediaDrive.read(client).length(name)!=size)throw new Failure("镜像已变化，请刷新。");
                try(var out=host.getContentResolver().openOutputStream(uri,"wt")){
                    if(out==null)throw new Failure("无法写入文件。");
                    if(data!=null)out.write(data);
                    else client.transfer(name,null,out,size,counter(size));
                }
                return true;
            },unused->message("已保存到所选位置。")));
    }

    private void extract(String name){
        run("正在读取 U 盘根目录…",()->{
            MediaDrive current=MediaDrive.read(client);
            if(!current.idle||current.length(name)!=TransferDisk.SIZE)throw new Failure("请先安全弹出并断开介质。");
            var out=new java.io.ByteArrayOutputStream(TransferDisk.SIZE);
            client.transfer(name,null,out,TransferDisk.SIZE,counter(TransferDisk.SIZE));
            return TransferDisk.read(out.toByteArray(),TransferDisk.serial(name));
        },files->{
            page("保存 U 盘文件",true);
            if(files.isEmpty())note("根目录内没有可保存的普通文件。");
            files.forEach((file,bytes)->action(file+"   "+bytes.length+" B",()->saveMedia(file,bytes,bytes.length)));
            action("返回介质管理",this::media);
        });
    }

    private void media(){
        run("正在读取虚拟介质…",()->MediaDrive.read(client),state->{
            page("文件传输与虚拟介质",true);
            if(state.attached){
                note("当前连接  "+state.selected);
                action("断开介质",()->confirm("已从电脑安全弹出？","正在写入时断开可能丢失数据。",()->
                        write(()->{MediaDrive.eject(client,state.selected);return null;},this::media)));
            }else if(state.idle){
                action("发送文件 · 临时 U 盘",()->pickFile(true));
                action("接收文件 · 创建空白 U 盘",()->attachTemporary(false,n->TransferDisk.usb(TransferDisk.serial(n),null,null)));
                action("文字或图片 · 只读光盘",this::type);
                action("上传已有镜像",()->pickFile(false));
                note("电脑可写入临时 U 盘根目录。安全弹出并断开后，点镜像提取文件。");
            }else note("设备正忙，请稍后刷新。");
            action("刷新",this::media);
            var saved=receipts();
            for(var names=state.images.keys();names.hasNext();){
                String name=names.next();
                long size;
                try{size=state.length(name);}catch(Failure unavailable){continue;}
                boolean own=saved.getLong(name,-1)==size;
                if(own)client.receipts.put(name,size);
                action((own?"临时 · ":"")+name+"\n"+size+" B",()->{
                    page("镜像操作",true);note(name);
                    if(state.idle){
                        if(own&&name.endsWith(".img")&&size==TransferDisk.SIZE){
                            action("提取 U 盘文件",()->extract(name));
                            action("重新连接可写 U 盘",()->mount(name,true));
                        }
                        action("只读挂载",()->mount(name,false));
                        if(own)action("清理本机创建的镜像",()->confirm("永久删除所选镜像？",name+"\n请确认已保存所需文件。",()->
                            write(()->{state.remove(client,name);saved.edit().remove(name).apply();return null;},this::media)));
                    }
                    if(!state.attached||!state.selected.equals(name))action("下载完整镜像",()->saveMedia(name,null,size));
                    action("返回介质管理",this::media);
                });
            }
        });
    }

    private void mount(String name,boolean rw){
        confirm(rw?"允许电脑写入临时 U 盘？":"以只读方式挂载？",name,()->
            write(()->{MediaDrive.mount(client,name,rw);return null;},this::media));
    }

    private JSONObject optional(Api api) throws IOException {
        try { return client.info(api); }
        catch (Failure e) { if (e.expired) throw e; return new JSONObject(); }
    }

    private void power() {
        run("正在读取设备能力…", () -> new JSONObject[]{optional(Api.HOSTS),optional(Api.ATX),optional(Api.FINGER)}, info -> {
            page("网络唤醒与电源", true);
            EditText mac = input("MAC 地址", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
            action("网络唤醒", () -> wake(mac.getText().toString()));
            JSONArray hosts = info[0].optJSONArray("devices");
            if (hosts != null) for (int i = 0; i < Math.min(64, hosts.length()); i++) {
                JSONObject entry = hosts.optJSONObject(i);
                if (entry == null) continue;
                try {
                    String address = DeviceSettings.mac(entry.optString("mac"));
                    action("唤醒 " + entry.optString("name", "") + "  " + address, () -> wake(address));
                } catch (Failure ignored) { /* skip malformed firmware entries */ }
            }
            if (DeviceSettings.canPower(info[1])) {
                JSONObject leds = info[1].optJSONObject("leds");
                note(leds != null && leds.opt("power") instanceof Boolean
                        ? (leds.optBoolean("power") ? "ATX · 电源灯亮" : "ATX · 电源灯灭") : "ATX 电源");
                powerCommand("按电源键", "power");
                powerCommand("硬件重启", "reset");
                powerCommand("长按强制关机", "power_long");
            }
            if (Boolean.TRUE.equals(info[2].opt("exist"))) {
                action("手指机器人 · 短按 0.5 秒", () -> confirm("触发机械按键？", "请确认机械臂的位置及目标按键。", () ->
                        write(() -> {
                            if (!Boolean.TRUE.equals(client.info(Api.FINGER).opt("exist"))) throw new Failure("设备未连接。");
                            client.call(Api.PRESS, "angle_enum","1","press_time","500");
                            return null;
                        }, this::power)));
            }
            action("重新读取", this::power);
        });
    }

    private void powerCommand(String title, String key) {
        action(title, () -> confirm(title + "？", "这会直接操作受控电脑，可能丢失未保存的数据。", () ->
                write(() -> { DeviceSettings.power(client, key); return null; }, this::power)));
    }

    private void wake(String text) {
        try {
            String mac = DeviceSettings.mac(text);
            confirm("发送唤醒包？", mac, () -> write(() -> { client.call(Api.WAKE, "mac", mac); return null; }, this::menu));
        } catch (Failure error) { message(error.getMessage()); }
    }
}

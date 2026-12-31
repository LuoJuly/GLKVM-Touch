package io.github.luojuly.glkvmtouch;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.content.res.ColorStateList;
import android.os.Build;
import android.os.Bundle;
import android.text.InputType;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.PopupMenu;
import android.widget.RadioButton;
import android.widget.RadioGroup;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;

import java.io.IOException;
import java.io.OutputStream;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import static android.view.ViewGroup.LayoutParams.MATCH_PARENT;
import static android.view.ViewGroup.LayoutParams.WRAP_CONTENT;

public final class MainActivity extends Activity {
    int paper, card, ink, sub, tint;
    private FrameLayout root;
    private ScrollView home;
    private LinearLayout recent;
    private Button checkRecent;
    private final Map<String, SavedDeviceProbe.Result> results = new HashMap<>();
    private final Map<String, SavedDeviceProbe> pending = new HashMap<>();
    private ExecutorService checks;
    private EditText field;
    private SharedPreferences devices;
    private final RecentDevices history = new RecentDevices();
    private ConsoleAssets assets;
    private SessionView session;
    private NativeDesktop desktop;
    private LanBrowser browser;
    private PrivacyGate gate;
    RunLog log;
    private Runnable deferred;

    @Override protected void attachBaseContext(android.content.Context base){
        int theme=base.getSharedPreferences("appearance",0).getInt("theme",0);
        if(theme!=0){
            Configuration config=new Configuration(base.getResources().getConfiguration());
            config.uiMode=(config.uiMode & ~Configuration.UI_MODE_NIGHT_MASK) |
                    (theme==2?Configuration.UI_MODE_NIGHT_YES:Configuration.UI_MODE_NIGHT_NO);
            base=base.createConfigurationContext(config);
        }
        super.attachBaseContext(base);
    }
    private DevicePanel panel;
    private static final int SAVE_FRAME = 71;
    private Bitmap pendingFrame;
    private DevicePanel pickerOwner;
    private java.util.function.Consumer<Uri> pickerCallback;

    void document(DevicePanel owner, String name, String mime, java.util.function.Consumer<Uri> callback) {
        if(pickerCallback!=null)return;
        Intent pick=new Intent(name==null?Intent.ACTION_OPEN_DOCUMENT:Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE).setType(mime);
        if(name!=null) pick.putExtra(Intent.EXTRA_TITLE,name);
        try{
            startActivityForResult(pick,83);
            pickerOwner=owner;
            pickerCallback=callback;
        }catch(ActivityNotFoundException | SecurityException e){
            Toast.makeText(this,"无法打开系统文件选择器",Toast.LENGTH_SHORT).show();
        }
    }

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        log=new RunLog(this);
        log.record(DiagnosticLog.Event.OPEN);
        root = new FrameLayout(this);
        applyPalette();
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            root.setOnApplyWindowInsetsListener((view, insets) -> {
                android.graphics.Insets edge = insets.getInsets(WindowInsets.Type.systemBars() |
                        WindowInsets.Type.ime() | WindowInsets.Type.displayCutout());
                view.setPadding(edge.left, edge.top, edge.right, edge.bottom);
                return WindowInsets.CONSUMED;
            });
        }
        setContentView(root);
        devices = getSharedPreferences("local-devices", MODE_PRIVATE);
        restoreRecent();
        renderHome();
        gate=new PrivacyGate(this);
        if (Build.VERSION.SDK_INT >= 33) {
            setRecentsScreenshotEnabled(false);
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::back);
        }
    }

    private void applyPalette() {
        boolean dark = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        paper = dark ? 0xff10141d : 0xfff4f6fa;
        card = dark ? 0xff1a202b : 0xffffffff;
        ink = dark ? 0xfff2f5fa : 0xff191e29;
        sub = dark ? 0xffaab4c5 : 0xff646c7c;
        tint = dark ? 0xffa7b4ff : 0xff5665db;
        root.setBackgroundColor(paper);
    }

    @Override public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        int previous = paper;
        applyPalette();
        if (previous == paper) return;
        // Reinflate the home palette without replacing a connected WebView.
        if (Build.VERSION.SDK_INT >= 29) getTheme().rebase();
        String address = field.getText().toString();
        root.removeView(home);
        renderHome();
        field.setText(address);
        if (session != null || desktop != null) home.setVisibility(View.GONE);
        if (Build.VERSION.SDK_INT >= 30) {
            int icons = android.view.WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS |
                    android.view.WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
            android.view.WindowInsetsController controller = root.getWindowInsetsController();
            if (controller != null) controller.setSystemBarsAppearance(paper == 0xff10141d ? 0 : icons, icons);
        }
    }

    int dp(float amount) { return Math.round(amount * getResources().getDisplayMetrics().density); }

    GradientDrawable surface(int background, int radius) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(background);
        shape.setCornerRadius(dp(radius));
        return shape;
    }

    TextView label(String text, int size, int color, boolean bold) {
        TextView label = new TextView(this);
        label.setText(text);
        label.setTextSize(size);
        label.setTextColor(color);
        label.setIncludeFontPadding(false);
        if (bold) label.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        label.setGravity(Gravity.CENTER_VERTICAL);
        return label;
    }

    Button button(String text, int fg, int bg, Runnable action) {
        Button button = new Button(this);
        button.setText(text);
        button.setTextSize(15);
        button.setAllCaps(false);
        button.setTextColor(fg);
        button.setMinWidth(0);
        button.setMinimumWidth(0);
        button.setMinHeight(dp(48));
        button.setMinimumHeight(dp(48));
        button.setPadding(dp(10), dp(8), dp(10), dp(8));
        button.setStateListAnimator(null);
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(0x205665db), surface(bg, 13), null));
        button.setOnClickListener(v -> action.run());
        return button;
    }

    private LinearLayout column() {
        LinearLayout block = new LinearLayout(this);
        block.setOrientation(LinearLayout.VERTICAL);
        return block;
    }

    private void add(LinearLayout block, View child, int top) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT);
        p.topMargin = dp(top);
        block.addView(child, p);
    }

    private void renderHome() {
        home = new ScrollView(this);
        home.setFillViewport(true);
        home.setOverScrollMode(View.OVER_SCROLL_IF_CONTENT_SCROLLS);
        LinearLayout shell = column();
        shell.setGravity(Gravity.CENTER_HORIZONTAL);
        home.addView(shell, MATCH_PARENT, WRAP_CONTENT);
        LinearLayout body = column();
        shell.addView(body, MATCH_PARENT, WRAP_CONTENT);
        shell.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            int width = Math.min(dp(620), Math.max(0, r - l - dp(32)));
            if (body.getLayoutParams().width != width) {
                body.getLayoutParams().width = width;
                body.requestLayout();
            }
        });
        LinearLayout header = new LinearLayout(this);
        header.setGravity(Gravity.CENTER_VERTICAL);
        ImageView icon = new ImageView(this);
        icon.setImageResource(R.drawable.glkvm_touch);
        icon.setBackground(surface(card, 13));
        icon.setClipToOutline(true);
        header.addView(icon, dp(46), dp(46));
        TextView title = label("GLKVM Touch", 25, ink, true);
        title.setPadding(dp(12), 0, 0, 0);
        header.addView(title, new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f));
        header.addView(button("设置", ink, card, this::showSettings), dp(68), WRAP_CONTENT);
        add(body, header, 24);

        LinearLayout local = column();
        local.setPadding(dp(16), dp(18), dp(16), dp(16));
        local.setBackground(surface(card, 18));
        add(local, label("局域网连接", 18, ink, true), 0);
        add(local, label("连接同一网络下的设备，请使用受信任的 HTTPS 证书。", 13, sub, false), 8);
        field = new EditText(this);
        field.setHint("内网 IP 或 .local 主机名，可带端口");
        field.setTextSize(15);
        field.setTextColor(ink);
        field.setHintTextColor(sub);
        field.setSingleLine(true);
        field.setMaxLines(1);
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI |
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        field.setImeOptions(EditorInfo.IME_ACTION_GO);
        field.setOnEditorActionListener((v, action, event) -> {
            if (action != EditorInfo.IME_ACTION_GO) return false;
            openLocal();
            return true;
        });
        field.setPadding(dp(12), dp(12), dp(12), dp(12));
        field.setBackground(surface(paper, 12));
        field.setMinHeight(dp(50));
        add(local, field, 16);
        add(local, button("远程桌面与设备管理", card, ink, () -> manage(PageScope.local(field.getText().toString()))), 12);
        add(local, button("使用网页连接", ink, paper, this::openLocal), 8);
        add(local, button("查找本地设备",ink,paper,()->browser=new LanBrowser(this,scope->{
            field.setText(scope.startUrl);field.setSelection(field.length());
        })),8);
        add(body, local, 22);

        LinearLayout quick = new LinearLayout(this);
        quick.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams cloud = new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f);
        cloud.rightMargin = dp(6);
        quick.addView(button("国内云设备", tint, card, () -> manage(PageScope.cloud())), cloud);
        LinearLayout.LayoutParams practice = new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f);
        practice.leftMargin = dp(6);
        quick.addView(button("鼠标练习", ink, card, () -> open(PageScope.practice())), practice);
        add(body, quick, 12);

        LinearLayout headerRow = new LinearLayout(this);
        headerRow.setGravity(Gravity.CENTER_VERTICAL);
        headerRow.addView(label("最近设备", 17, ink, true), new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1));
        checkRecent = button("检测连接", ink, paper, this::toggleChecks);
        headerRow.addView(checkRecent, WRAP_CONTENT, WRAP_CONTENT);
        add(body, headerRow, 18);
        recent = column();
        add(body, recent, 4);
        updateRecent();
        TextView note = label("GLKVM Touch  ·  非官方客户端", 12, sub, false);
        note.setGravity(Gravity.CENTER);
        note.setPadding(0, dp(26), 0, dp(24));
        add(body, note, 0);
        root.addView(home);
    }

    private void showSettings() {
        ScrollView scroll = new ScrollView(this);
        LinearLayout content = column();
        scroll.addView(content, MATCH_PARENT, WRAP_CONTENT);
        content.setPadding(dp(20), dp(12), dp(20), dp(12));
        add(content, label("连接桌面后，可在「更多操作 → 触控设置」调整指针、滚动和防误触。", 14, sub, false), 0);
        var appearance=getSharedPreferences("appearance",0);
        String[] themes={"跟随系统","浅色","深色"};
        int theme=appearance.getInt("theme",0);
        add(content,button("外观 · "+themes[theme],ink,paper,()->new AlertDialog.Builder(this)
                .setTitle("外观").setSingleChoiceItems(themes,theme,(d,index)->{
                    d.dismiss();appearance.edit().putInt("theme",index).apply();recreate();
                }).show()),14);
        add(content,button("应用锁 · "+(gate.enabled()?"已开启":"已关闭"),ink,paper,gate::change),8);
        add(content,button("运行日志",ink,paper,log::show),8);
        add(content,button("清除登录数据",ink,paper,()->new AlertDialog.Builder(this)
                .setTitle("清除本机登录数据？").setMessage("移除设备管理员密码、国内云登录和网页 Cookie。保留设备列表、EDID 备份和文件。")
                .setNegativeButton("取消",null).setPositiveButton("清除",(d,w)->{
                    var prefs=getSharedPreferences("native-devices",0);
                    log.record(DiagnosticLog.Event.CLEAR);
                    var editor=prefs.edit();
                    for(String key:prefs.getAll().keySet())if(key.startsWith("admin:"))editor.remove(key);
                    editor.apply();
                    android.webkit.WebStorage.getInstance().deleteAllData();
                    android.webkit.CookieManager.getInstance().removeAllCookies(removed->
                            Toast.makeText(this,"已清除登录数据",Toast.LENGTH_SHORT).show());
                }).show()),8);
        add(content,button("连接与手势指南",ink,paper,this::guide),8);
        Button coffee = button("请我喝杯咖啡", ink, paper, this::showCoffee);
        coffee.setCompoundDrawablesRelativeWithIntrinsicBounds(R.drawable.ic_coffee, 0, 0, 0);
        androidx.core.widget.TextViewCompat.setCompoundDrawableTintList(coffee, ColorStateList.valueOf(ink));
        coffee.setCompoundDrawablePadding(dp(12));
        coffee.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        add(content, coffee, 18);
        new AlertDialog.Builder(this).setTitle("设置").setView(scroll)
                .setPositiveButton("完成", null).show();
    }

    private void guide(){
        String[] titles={"① 选择连接","② 直接触摸","③ 调整画面","④ 虚拟鼠标","⑤ 传输文件"};
        String[] body={
            "同一网络  →  查找本地设备\n外出使用  →  国内云设备\n\n核对设备地址，登录管理员账号，点「打开远程桌面」。首次使用可先打开鼠标练习。",
            "● 轻点左击     ● … 长按右击\n● ● ↕  双指同向移动滚动页面\n\n在更多操作的触控设置里切换触控板。开启后滑动移动指针，轻点在当前指针处点击。",
            "← ●     ● →   双指张开放大\n● ● ● →   三指移动放大后的画面\n\n锁定后本地画面固定。在应用内串流桌面捏合会发送 Ctrl + 滚轮。",
            "⠿  滑动定位或轻点左击\nL  按住拖动    R  右击    ↕  滚轮\n\n点鼠标旁的折叠箭头展开按键。工具栏的锁和鼠标可沿右侧拖动。",
            "电脑 → 手机  截图后框选取字或复制图片。\n手机 → 电脑  用系统键盘键入英文，中文和图片可挂载为光盘。\n双向文件  使用临时 U 盘，在电脑端安全弹出后再断开。"};
        new AlertDialog.Builder(this).setTitle("使用指南").setItems(titles,(d,i)->
                new AlertDialog.Builder(this).setTitle(titles[i]).setMessage(body[i])
                        .setNeutralButton("目录",(x,w)->guide()).setPositiveButton("知道了",null).show()).show();
    }

    private void showCoffee() {
        ScrollView scroll = new ScrollView(this);
        LinearLayout content = column();
        content.setPadding(dp(20), dp(12), dp(20), dp(8));
        scroll.addView(content, MATCH_PARENT, WRAP_CONTENT);
        add(content, label("感谢你支持 LuoJuly 维护 GLKVM Touch。赞赏完全自愿，不影响功能使用。", 14, sub, false), 0);
        RadioGroup methods = new RadioGroup(this);
        methods.setOrientation(LinearLayout.HORIZONTAL);
        for (String name : new String[]{"微信", "支付宝"}) {
            RadioButton choice = new RadioButton(this);
            choice.setId(View.generateViewId());
            choice.setText(name);
            methods.addView(choice, new RadioGroup.LayoutParams(0, dp(48), 1f));
        }
        add(content, methods, 8);
        ImageView code = new ImageView(this);
        code.setAdjustViewBounds(true);
        code.setMaxHeight(dp(240));
        code.setScaleType(ImageView.ScaleType.FIT_CENTER);
        add(content, code, 4);
        TextView recipient = label("", 16, ink, true);
        recipient.setGravity(Gravity.CENTER);
        add(content, recipient, 12);
        Button alipay = button("打开支付宝 ↗", card, ink, this::openAlipay);
        add(content, alipay, 12);
        int wechatId = methods.getChildAt(0).getId();
        methods.setOnCheckedChangeListener((group, id) -> {
            boolean wechat = id == wechatId;
            code.setImageResource(wechat ? R.drawable.coffee_wechat : R.drawable.coffee_alipay);
            code.setContentDescription(wechat ? "微信收款码" : "支付宝收款码");
            recipient.setText(wechat ? "微信 · 七月(**奇)" : "支付宝 · 3D打印小世界");
            alipay.setVisibility(wechat ? View.GONE : View.VISIBLE);
        });
        methods.check(wechatId);
        add(content, button("保存收款码", ink, paper, () -> {
            boolean wechat = methods.getCheckedRadioButtonId() == wechatId;
            int resource = wechat ? R.drawable.coffee_wechat : R.drawable.coffee_alipay;
            savePng(BitmapFactory.decodeResource(getResources(), resource),
                    wechat ? "LuoJuly-WeChat.png" : "LuoJuly-Alipay.png");
        }), 12);
        add(content, label("付款前请核对收款方。也可以保存收款码，再用相应应用从相册识别。", 14, sub, false), 12);
        new AlertDialog.Builder(this).setTitle("请我喝杯咖啡").setView(scroll)
                .setPositiveButton("完成", null).show();
    }

    private void openAlipay() {
        Uri link = new Uri.Builder().scheme("alipays").authority("platformapi").path("/startapp")
                .appendQueryParameter("appId", "20000067")
                .appendQueryParameter("url", "https://qr.alipay.com/2m610324rhm8pk2xfrsbmee")
                .build();
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, link).setPackage("com.eg.android.AlipayGphone"));
        } catch (ActivityNotFoundException | SecurityException e) {
            Toast.makeText(this, "未能打开支付宝。请保存收款码，再用支付宝「扫一扫」从相册选择。", Toast.LENGTH_LONG).show();
        }
    }

    private void restoreRecent() {
        try {
            JSONArray json = new JSONArray(devices.getString("recent-v2", devices.getString("origins", "[]")));
            for (int i = 0; i < json.length(); i++) {
                JSONArray item = json.optJSONArray(i);
                if (item == null) history.restore(json.optString(i), "", false);
                else history.restore(item.optString(0), item.optString(1), item.optBoolean(2));
            }
        } catch (org.json.JSONException | ClassCastException ignored) { /* Ignore invalid local entries. */ }
    }

    private void saveRecent() {
        stopChecks();
        JSONArray data = new JSONArray();
        for (RecentDevices.Entry item : history.chronological()) {
            data.put(new JSONArray().put(item.url).put(item.alias).put(item.pinned));
        }
        devices.edit().putString("recent-v2", data.toString()).remove("origins").apply();
        updateRecent();
    }

    private void stopChecks() {
        if (checks != null) {
            checks.shutdownNow();
            checks = null;
        }
        for (SavedDeviceProbe probe : pending.values()) probe.cancel();
        pending.clear();
        results.clear();
    }

    private void toggleChecks() {
        if (checks != null) {
            stopChecks();
        } else {
            results.clear();
            checks = Executors.newFixedThreadPool(4);
            for (RecentDevices.Entry entry : history.displayed()) {
                String url = entry.url;
                SavedDeviceProbe probe = new SavedDeviceProbe();
                pending.put(url, probe);
                checks.execute(() -> {
                    Runnable timeout = () -> {
                        if (pending.get(url) != probe) return;
                        probe.cancel();
                        finishCheck(url, probe, SavedDeviceProbe.Result.UNREACHABLE);
                    };
                    root.postDelayed(timeout, 5000);
                    SavedDeviceProbe.Result result = probe.check(url);
                    root.removeCallbacks(timeout);
                    runOnUiThread(() -> finishCheck(url, probe, result));
                });
            }
        }
        updateRecent();
    }

    private void finishCheck(String url, SavedDeviceProbe probe, SavedDeviceProbe.Result result) {
        if (pending.get(url) != probe) return;
        pending.remove(url);
        results.put(url, result);
        if (pending.isEmpty()) {
            checks.shutdown();
            checks = null;
        }
        updateRecent();
    }

    private void updateRecent() {
        recent.removeAllViews();
        List<RecentDevices.Entry> entries = history.displayed();
        checkRecent.setVisibility(entries.isEmpty() ? View.GONE : View.VISIBLE);
        checkRecent.setText(checks == null ? "检测连接" : "停止检测");
        if (!pending.isEmpty() || !results.isEmpty())
            add(recent, label("仅检测已保存地址的 HTTPS 响应，不会登录设备。", 12, sub, false), 4);
        if (entries.isEmpty()) add(recent, label("保存后可在这里一键连接。", 14, sub, false), 8);
        for (RecentDevices.Entry item : entries) {
            LinearLayout row = new LinearLayout(this);
            row.setBackground(surface(card, 14));
            row.setGravity(Gravity.CENTER_VERTICAL);
            LinearLayout connect = column();
            connect.setMinimumHeight(dp(56));
            connect.setGravity(Gravity.CENTER_VERTICAL);
            connect.setBackground(new RippleDrawable(ColorStateList.valueOf(0x205665db), surface(card, 14), null));
            connect.setOnClickListener(v -> manage(PageScope.local(item.url)));
            connect.setPadding(dp(16), dp(10), dp(4), dp(10));
            TextView title = label((item.pinned ? "★  " : "") + item.title(), 15, item.pinned ? tint : ink, true);
            title.setSingleLine();
            title.setEllipsize(TextUtils.TruncateAt.MIDDLE);
            add(connect, title, 0);
            if (!item.alias.isEmpty()) {
                TextView address = label(item.address(), 12, sub, false);
                address.setSingleLine();
                address.setEllipsize(TextUtils.TruncateAt.MIDDLE);
                add(connect, address, 4);
            }
            SavedDeviceProbe.Result result = results.get(item.url);
            String status = result != null ? result.label : pending.containsKey(item.url) ? "检测中…" : "";
            if (!status.isEmpty()) add(connect, label(status, 13, sub, false), 4);
            connect.setContentDescription("连接 " + item.title() + (item.alias.isEmpty() ? "" : "，" + item.address())
                    + (status.isEmpty() ? "" : "，" + status));
            row.addView(connect, new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1));
            Button menu = button("•••", sub, card, () -> {});
            menu.setContentDescription("管理 " + item.title());
            menu.setOnClickListener(v -> showMenu(menu, item));
            connect.setOnLongClickListener(v -> { showMenu(menu, item); return true; });
            row.addView(menu, dp(52), dp(52));
            add(recent, row, 8);
        }
    }

    private void showMenu(View anchor, RecentDevices.Entry item) {
        PopupMenu menu = new PopupMenu(this, anchor);
        menu.getMenu().add("使用网页连接").setOnMenuItemClickListener(action -> {
            open(PageScope.local(item.url));return true;
        });
        android.content.pm.ShortcutManager shortcuts=getSystemService(android.content.pm.ShortcutManager.class);
        if(shortcuts!=null&&shortcuts.isRequestPinShortcutSupported())
            menu.getMenu().add("添加到主屏幕").setOnMenuItemClickListener(action->{
                String id=java.util.UUID.nameUUIDFromBytes(item.url.getBytes(java.nio.charset.StandardCharsets.UTF_8)).toString();
                Intent target=new Intent(this,MainActivity.class).setAction("glkvm.saved").putExtra("shortcut",id);
                var shortcut=new android.content.pm.ShortcutInfo.Builder(this,id).setShortLabel(item.title())
                        .setIcon(android.graphics.drawable.Icon.createWithResource(this,R.mipmap.launcher)).setIntent(target).build();
                shortcuts.requestPinShortcut(shortcut,null);
                return true;
            });
        menu.getMenu().add("设备管理").setOnMenuItemClickListener(action -> {
            manage(PageScope.local(item.url));
            return true;
        });
        menu.getMenu().add(item.pinned ? "取消置顶" : "置顶").setOnMenuItemClickListener(action -> {
            history.update(item.url, item.alias, !item.pinned);
            saveRecent();
            return true;
        });
        menu.getMenu().add("重命名").setOnMenuItemClickListener(action -> {
            EditText input = new EditText(this);
            input.setSingleLine();
            input.setText(item.alias);
            input.setHint("名称选填，最多 24 字");
            input.setSelection(input.length());
            input.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
            LinearLayout box = column();
            box.setPadding(dp(20), dp(8), dp(20), 0);
            box.addView(input);
            new AlertDialog.Builder(this).setTitle("重命名设备").setMessage(item.address()).setView(box)
                    .setNegativeButton("取消", null).setPositiveButton("保存", (dialog, which) -> {
                        history.update(item.url, input.getText().toString(), item.pinned);
                        saveRecent();
                    }).show();
            return true;
        });
        menu.getMenu().add("移除").setOnMenuItemClickListener(action -> {
            new AlertDialog.Builder(this).setTitle("移除最近设备？").setMessage(item.address())
                    .setNegativeButton("取消", null).setPositiveButton("移除", (dialog, which) -> {
                        history.remove(item.url);
                        saveRecent();
                    }).show();
            return true;
        });
        menu.show();
    }

    void systemInput(PageScope target){
        if(panel!=null||desktop==null)return;
        manage(target);
        if(panel!=null)panel.type();
    }

    void manage(PageScope target) {
        if (panel != null) return;
        if (target == null || target.mode == PageScope.Mode.PRACTICE) {
            field.setError("请输入局域网 IPv4 或 .local 主机名，可带 HTTPS 端口。");
            field.requestFocus();
            return;
        }
        stopChecks();
        updateRecent();
        if(desktop!=null)desktop.stopAdaptation();
        panel = new DevicePanel(this, target, desktop == null ? null : desktop.client);
        panel.show();
    }

    void panelClosed(DevicePanel dismissed) {
        if (panel == dismissed) panel = null;
        if (desktop != null) desktop.refreshMouse();
    }

    String desktopBack(){ return assets.back; }

    boolean openDesktop(PageScope scope, DeviceClient client) {
        if (!NativeDesktop.supported()) {
            Toast.makeText(this,"请升级 Android System WebView 或使用网页连接",Toast.LENGTH_LONG).show();
            return false;
        }
        try {
            if (assets == null) assets = new ConsoleAssets(getAssets());
            String script = assets.desktop(getAssets());
            if (session != null) {
                root.removeView(session.container);
                session.dispose();
                session = null;
            }
            desktop = new NativeDesktop(this,scope,client,assets,script);
            home.setVisibility(View.GONE);
            root.addView(desktop.container);
            return true;
        } catch (IOException error) {
            Toast.makeText(this,"无法读取桌面组件",Toast.LENGTH_SHORT).show();
            return false;
        }
    }

    void rememberDevice(PageScope target) {
        if (history.visit(target)) saveRecent();
    }

    private void openLocal() {
        PageScope target = PageScope.local(field.getText().toString());
        if (target == null) {
            field.setError("请输入内网 IPv4 或 .local 主机名。请勿填写密码、路径或查询参数。");
            field.requestFocus();
        } else {
            field.setError(null);
            open(target);
        }
    }

    private void open(PageScope target) {
        if (target == null || session != null) return;
        stopChecks();
        updateRecent();
        if (assets == null) {
            try { assets = new ConsoleAssets(getAssets()); }
            catch (IOException e) {
                new AlertDialog.Builder(this).setMessage("应用资源不完整，请重新安装。")
                        .setPositiveButton("确定", null).show();
                return;
            }
        }
        if (target.mode == PageScope.Mode.LOCAL) {
            if (history.visit(target)) saveRecent();
            else Toast.makeText(this, "10 台设备均已置顶，本次仅连接。", Toast.LENGTH_LONG).show();
        }
        getSystemService(InputMethodManager.class).hideSoftInputFromWindow(root.getWindowToken(), 0);
        field.clearFocus();
        home.setVisibility(View.GONE);
        session = new SessionView(this, target, assets);
        log.record(DiagnosticLog.Event.WEB);
        root.addView(session.container);
        session.start();
    }

    void saveFrame(Bitmap frame) {
        savePng(frame, "GLKVM-" + System.currentTimeMillis() + ".png");
    }

    private void savePng(Bitmap frame, String filename) {
        if (pendingFrame != null) return;
        Intent create = new Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("image/png")
                .putExtra(Intent.EXTRA_TITLE, filename);
        pendingFrame = frame;
        try {
            startActivityForResult(create, SAVE_FRAME);
        } catch (ActivityNotFoundException | SecurityException unavailable) {
            pendingFrame = null;
            Toast.makeText(this, "无法打开系统文件选择器", Toast.LENGTH_SHORT).show();
        }
    }

    private java.util.function.Consumer<Uri> videoExport;
    void exportRecording(String name,String type,java.util.function.Consumer<Uri> result){
        videoExport=result;
        try{
            startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).setType(type)
                    .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_TITLE,name),95);
        }catch(ActivityNotFoundException | SecurityException e){videoExport=null;result.accept(null);}
    }

    @Override public void onPictureInPictureModeChanged(boolean active, Configuration config){
        super.onPictureInPictureModeChanged(active,config);
        if(desktop!=null)desktop.picture(active);
    }

    @Override public void onRequestPermissionsResult(int request,String[] permissions,int[] grants){
        super.onRequestPermissionsResult(request,permissions,grants);
        if(request==94&&desktop!=null&&permissions.length==1&&grants.length==1
                &&grants[0]==android.content.pm.PackageManager.PERMISSION_GRANTED)desktop.allowMedia(permissions[0]);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if(request==96||request==97){
            gate.result(request==97,result==RESULT_OK);
            if(!gate.locked()&&deferred!=null){var next=deferred;deferred=null;next.run();}
            return;
        }
        if(gate.locked()){
            deferred=()->onActivityResult(request,result,data);
            return;
        }
        if(request==98){log.finish(result==RESULT_OK&&data!=null?data.getData():null);return;}
        if(request==95){
            Uri uri=data==null?null:data.getData();
            if(videoExport!=null)videoExport.accept(result==RESULT_OK&&uri!=null&&"content".equals(uri.getScheme())?uri:null);
            videoExport=null;
            return;
        }
        if(request==83){
            var callback=pickerCallback;
            boolean active=pickerOwner==panel && panel!=null;
            pickerCallback=null;pickerOwner=null;
            Uri uri=data==null?null:data.getData();
            if(active&&result==RESULT_OK&&uri!=null&&"content".equals(uri.getScheme())&&callback!=null)
                callback.accept(uri);
            return;
        }
        if (request != SAVE_FRAME) return;
        Bitmap frame = pendingFrame;
        pendingFrame = null;
        if (result != RESULT_OK || frame == null) return;
        Uri target = data == null ? null : data.getData();
        if (target == null || !"content".equals(target.getScheme())) {
            Toast.makeText(this, "无法写入所选位置", Toast.LENGTH_SHORT).show();
            return;
        }
        new Thread(() -> {
            boolean saved;
            try (OutputStream out = getContentResolver().openOutputStream(target, "wt")) {
                saved = out != null && frame.compress(Bitmap.CompressFormat.PNG, 100, out);
            } catch (IOException | RuntimeException failure) {
                saved = false;
            }
            String message = saved ? "图片已保存" : "图片保存失败，请检查保存位置和可用空间";
            runOnUiThread(() -> Toast.makeText(getApplicationContext(), message, Toast.LENGTH_SHORT).show());
        }, "GLKVM-PNG").start();
    }

    void exitSession() {
        if (desktop != null && !isDestroyed() && !desktop.canExit()) return;
        disposeSession();
    }

    private void disposeSession() {
        if (panel != null) panel.close();
        if (desktop != null) {
            videoExport=null;
            root.removeView(desktop.container);
            desktop.dispose();
            desktop = null;
            pendingFrame = null;
            home.setVisibility(View.VISIBLE);
        }
        if (session == null) return;
        pendingFrame = null;
        SessionView old = session;
        session = null;
        root.removeView(old.container);
        old.dispose();
        home.setVisibility(View.VISIBLE);
    }

    void retry(PageScope target) {
        exitSession();
        if (desktop != null) return;
        open(target);
    }

    void back() {
        if (desktop != null) { desktop.back(); return; }
        if (session == null) { finish(); return; }
        session.requestBack(this::exitSession);
    }

    // API 33+ uses the platform OnBackInvokedDispatcher registered in onCreate.
    // This fallback handles legacy Android builds without a predictive back API.
    @android.annotation.SuppressLint("GestureBackNavigation")
    @Override public void onBackPressed() { back(); }
    @Override protected void onPause() {
        log.record(DiagnosticLog.Event.PAUSE);
        if (checks != null || !results.isEmpty()) {
            stopChecks();
            updateRecent();
        }
        if (session != null) session.pause();
        if (desktop != null) desktop.pause();
        super.onPause();
    }
    @Override protected void onResume() {
        super.onResume();
        gate.resume();
        if(gate.locked())return;
        log.record(DiagnosticLog.Event.RESUME);
        if("glkvm.saved".equals(getIntent().getAction())&&desktop==null&&session==null){
            String id=getIntent().getStringExtra("shortcut");
            getIntent().setAction(Intent.ACTION_MAIN);
            for(var item:history.displayed())if(java.util.UUID.nameUUIDFromBytes(
                    item.url.getBytes(java.nio.charset.StandardCharsets.UTF_8)).toString().equals(id)){
                manage(PageScope.local(item.url));break;
            }
        }
        if (session != null) session.resume();
        if (desktop != null) desktop.resume();
    }
    @Override protected void onStop() {
        if(browser!=null){browser.close();browser=null;}
        if (panel != null && panel!=pickerOwner) panel.close();
        if(!isInPictureInPictureMode())gate.lock();
        super.onStop();
    }
    @Override protected void onDestroy() {
        gate.close();
        disposeSession();
        super.onDestroy();
    }
}

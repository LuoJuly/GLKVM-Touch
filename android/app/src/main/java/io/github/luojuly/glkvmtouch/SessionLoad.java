package io.github.luojuly.glkvmtouch;

import android.webkit.WebViewClient;

/** Main-thread navigation state. Never retain login URLs or replay a navigation. */
final class SessionLoad {
    static final long SLOW_AFTER_MS = 12_000;
    private enum Stage { IDLE, LOADING, SLOW, VISIBLE, FAILED, CLOSED }
    private Stage stage = Stage.IDLE;
    private int generation;
    private boolean backPending;
    private boolean controlsPending, controlsReady;

    boolean active() { return stage != Stage.FAILED && stage != Stage.CLOSED; }
    int generation() { return generation; }
    boolean current(int expected) { return active() && generation == expected; }

    int begin() {
        if (!active()) throw new IllegalStateException("Session ended");
        stage = Stage.LOADING;
        backPending = false;
        controlsPending = controlsReady = false;
        return ++generation;
    }

    boolean beginControls() {
        if (stage != Stage.VISIBLE || controlsPending || controlsReady) return false;
        controlsPending = true;
        return true;
    }

    void finishControls(int expected, boolean success) {
        if (!current(expected) || !controlsPending) return;
        controlsPending = false;
        controlsReady = success;
    }

    boolean canReconnect(int expected) {
        return current(expected) && stage == Stage.VISIBLE;
    }

    boolean beginBack() {
        if (!active() || backPending) return false;
        backPending = true;
        return true;
    }

    boolean finishBack(int expected) {
        if (!current(expected) || !backPending) return false;
        backPending = false;
        return true;
    }

    boolean markSlow(int expected) {
        if (!current(expected) || stage != Stage.LOADING) return false;
        stage = Stage.SLOW;
        return true;
    }

    void visible() {
        if (active()) stage = Stage.VISIBLE;
    }

    boolean fail() {
        if (!active()) return false;
        stage = Stage.FAILED;
        return true;
    }

    boolean canRetry() { return stage == Stage.SLOW || stage == Stage.FAILED; }
    void close() { stage = Stage.CLOSED; }

    static String networkProblem(PageScope.Mode mode, int error) {
        if (mode == PageScope.Mode.PRACTICE) return "本机练习页面未能打开，请重试或重新安装应用。";
        boolean local = mode == PageScope.Mode.LOCAL;
        return switch (error) {
            case WebViewClient.ERROR_HOST_LOOKUP -> local
                    ? "无法解析设备地址。请确认手机与设备在同一局域网，检查主机名或使用设备的内网 IP。"
                    : "无法解析云服务地址。请检查手机的网络和 DNS 设置。";
            case WebViewClient.ERROR_CONNECT -> local
                    ? "无法连接设备。请检查设备是否在线、局域网是否可达，以及 HTTPS 端口是否正确。"
                    : "无法连接云服务。请检查网络，稍后再试。";
            case WebViewClient.ERROR_TIMEOUT -> local
                    ? "设备响应超时。请检查设备电源和局域网连接。"
                    : "云服务响应超时。请检查网络，稍后再试。";
            case WebViewClient.ERROR_FAILED_SSL_HANDSHAKE ->
                    "HTTPS 握手失败，请检查证书、访问地址和系统时间。";
            case WebViewClient.ERROR_REDIRECT_LOOP ->
                    "页面反复跳转。请返回确认登录入口或设备地址。";
            default -> local ? "无法打开设备页面，请检查网络和设备地址。" : "无法打开云服务页面，请检查网络后重试。";
        };
    }
}

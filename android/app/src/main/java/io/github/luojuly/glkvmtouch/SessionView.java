package io.github.luojuly.glkvmtouch;

import android.annotation.SuppressLint;
import android.graphics.Color;
import android.net.http.SslError;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.webkit.CookieManager;
import android.webkit.PermissionRequest;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.SslErrorHandler;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.LinearLayout;
import android.widget.LinearLayout.LayoutParams;
import android.widget.ProgressBar;
import android.widget.TextView;

import java.io.ByteArrayInputStream;
import java.util.Collections;

import static android.view.ViewGroup.LayoutParams.MATCH_PARENT;
import static android.view.ViewGroup.LayoutParams.WRAP_CONTENT;
import static android.view.View.GONE;
import static android.view.View.INVISIBLE;
import static android.view.View.VISIBLE;
import static android.widget.LinearLayout.VERTICAL;

/** Navigation and source information are native siblings outside the page area. */
final class SessionView {
    final LinearLayout container;
    private final PageScope scope;
    private final ConsoleAssets assets;
    private final TextView source;
    private final ProgressBar progress;
    private WebView web;
    private final LinearLayout slow;
    private final LinearLayout problem;
    private final TextView explanation;
    private final SessionLoad load = new SessionLoad();
    private final DesktopCapture capture;
    private Runnable pendingHint;
    private boolean rendererGone;

    SessionView(MainActivity host, PageScope scope, ConsoleAssets assets) {
        this.scope = scope;
        this.assets = assets;
        capture = new DesktopCapture(host, assets.frame);
        container = new LinearLayout(host);
        container.setOrientation(VERTICAL);
        container.setBackgroundColor(host.card);
        LinearLayout toolbar = new LinearLayout(host);
        toolbar.setGravity(Gravity.CENTER_VERTICAL);
        toolbar.addView(host.button("返回", host.ink, host.card, host::back));
        source = host.label(scope.source(scope.startUrl), 13, host.sub, true);
        source.setSingleLine(true);
        source.setEllipsize(TextUtils.TruncateAt.MIDDLE);
        source.setTextDirection(View.TEXT_DIRECTION_LTR);
        source.setGravity(Gravity.CENTER);
        source.setOnClickListener(v -> showSource(host));
        toolbar.addView(source, new LayoutParams(0, WRAP_CONTENT, 1));
        if (scope.mode == PageScope.Mode.LOCAL) {
            toolbar.addView(host.button("设备", host.ink, host.card, () -> host.manage(scope)));
        }
        toolbar.addView(host.button("截图", host.ink, host.card, () -> {
            if (load.active() && scope.allows(web.getUrl())) capture.start(web);
        }));
        toolbar.addView(host.button("退出", host.tint, host.card, host::exitSession));
        container.addView(toolbar, MATCH_PARENT, WRAP_CONTENT);
        progress = new ProgressBar(host, null, android.R.attr.progressBarStyleHorizontal);
        container.addView(progress, MATCH_PARENT, host.dp(2));

        Runnable retry = () -> {
            if (load.canRetry()) host.retry(scope);
        };
        slow = new LinearLayout(host);
        slow.setGravity(Gravity.CENTER_VERTICAL);
        slow.setPadding(host.dp(16), host.dp(4), host.dp(8), host.dp(4));
        slow.setBackgroundColor(host.paper);
        slow.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        slow.addView(host.label("页面响应较慢，仍在连接…", 14, host.ink, false),
                new LayoutParams(0, WRAP_CONTENT, 1));
        slow.addView(host.button("重新连接", host.ink, host.card, retry));
        slow.setVisibility(GONE);
        container.addView(slow, MATCH_PARENT, WRAP_CONTENT);

        web = new WebView(host);
        container.addView(web, new LayoutParams(MATCH_PARENT, 0, 1));
        problem = new LinearLayout(host);
        problem.setOrientation(VERTICAL);
        problem.setGravity(Gravity.CENTER);
        problem.setPadding(host.dp(24), 0, host.dp(24), 0);
        explanation = host.label("", 15, host.ink, false);
        explanation.setGravity(Gravity.CENTER);
        explanation.setPadding(0, 0, 0, host.dp(16));
        problem.addView(explanation);
        problem.addView(host.button("重新连接", host.card, host.ink, retry));
        problem.setVisibility(GONE);
        container.addView(problem, new LayoutParams(MATCH_PARENT, 0, 1));
        configure();
    }

    private void showSource(MainActivity host) {
        int expected = load.generation();
        var dialog = new android.app.AlertDialog.Builder(host).setTitle("当前页面来源");
        if (scope.mode == PageScope.Mode.PRACTICE || !load.canReconnect(expected)) {
            dialog.setMessage(source.getText()).setPositiveButton("知道了", null);
        } else {
            String entry = scope.mode == PageScope.Mode.LOCAL ? "设备首页" : "云服务首页";
            dialog.setMessage(source.getText() + "\n\n画面卡住或触控失效时，可重新连接。当前页面将关闭，并从" + entry + "重新打开。")
                    .setNegativeButton("取消", null)
                    .setPositiveButton("重新连接", (d, which) -> {
                        if (load.canReconnect(expected)) host.retry(scope);
                    });
        }
        dialog.show();
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void configure() {
        web.setBackgroundColor(Color.WHITE);
        web.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(scope.mode != PageScope.Mode.PRACTICE);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setAllowFileAccessFromFileURLs(false);
        settings.setAllowUniversalAccessFromFileURLs(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setJavaScriptCanOpenWindowsAutomatically(false);
        settings.setSupportMultipleWindows(false);
        settings.setGeolocationEnabled(false);
        settings.setSafeBrowsingEnabled(true);
        settings.setMediaPlaybackRequiresUserGesture(false);
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, false);
        web.setWebChromeClient(new WebChromeClient() {
            @Override public void onProgressChanged(WebView view, int value) {
                if (!load.active()) return;
                progress.setProgress(value);
                progress.setVisibility(value == 100 ? INVISIBLE : VISIBLE);
            }
            @Override public void onPermissionRequest(PermissionRequest request) { request.deny(); }
        });
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                if (!load.active()) return true;
                if (request.isForMainFrame()) {
                    if (scope.allows(request.getUrl().toString())) return false;
                    fail("此地址不在当前会话的允许范围内，已停止跳转。");
                    return true;
                }
                return scope.mode == PageScope.Mode.PRACTICE || !"https".equals(request.getUrl().getScheme());
            }

            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                String url = request.getUrl().toString();
                if (scope.mode == PageScope.Mode.PRACTICE && request.isForMainFrame() && scope.allows(url)) {
                    return new WebResourceResponse("text/html", "UTF-8", 200, "OK", Collections.singletonMap(
                            "Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:"),
                            new ByteArrayInputStream(assets.practice));
                }
                if (scope.mode == PageScope.Mode.PRACTICE || !"https".equals(request.getUrl().getScheme())
                        || (request.isForMainFrame() && !scope.allows(url))) {
                    return new WebResourceResponse("text/plain", "UTF-8", 403, "Blocked", Collections.emptyMap(),
                            new ByteArrayInputStream(new byte[0]));
                }
                return null;
            }

            @Override public void onPageStarted(WebView view, String url, android.graphics.Bitmap icon) {
                if (!load.active()) return;
                if (!scope.allows(url)) { fail("已拦截不受信任的页面。"); return; }
                beginNavigation();
                source.setText(scope.source(url));
            }

            @Override public void onPageCommitVisible(WebView view, String url) {
                if (!load.active()) return;
                if (!scope.allows(url)) { fail("当前页面来源未通过验证。"); return; }
                if (scope.sameSource(url, view.getUrl())) pageVisible(url);
            }

            @Override public void onPageFinished(WebView view, String url) {
                if (load.active() && scope.sameSource(url, view.getUrl())) pageVisible(url);
            }

            @Override public void doUpdateVisitedHistory(WebView view, String url, boolean isReload) {
                if (load.active() && scope.sameSource(url, view.getUrl())) requestControls(scope.source(url));
            }

            @Override public void onReceivedSslError(WebView view, SslErrorHandler handler, SslError error) {
                handler.cancel();
                fail("HTTPS 证书未通过验证，已停止连接。请检查设备证书、访问地址和系统时间。");
            }

            @Override public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                if (!request.isForMainFrame()) return;
                fail(SessionLoad.networkProblem(scope.mode, error.getErrorCode()));
            }

            @Override public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
                rendererGone = true;
                // Never reuse a dead renderer, even if the old page was already failing.
                fail(detail.didCrash() ? "网页进程异常退出，重新连接可再次打开页面。"
                        : "系统已回收网页进程，重新连接可再次打开页面。");
                releaseWebView();
                return true;
            }
        });
    }

    private void beginNavigation() {
        capture.cancel(false);
        clearHint();
        int expected = load.begin();
        if (scope.mode == PageScope.Mode.PRACTICE) return;
        pendingHint = () -> {
            if (load.markSlow(expected)) slow.setVisibility(VISIBLE);
        };
        container.postDelayed(pendingHint, SessionLoad.SLOW_AFTER_MS);
    }

    private void clearHint() {
        if (pendingHint != null) container.removeCallbacks(pendingHint);
        pendingHint = null;
        slow.setVisibility(GONE);
    }

    private void pageVisible(String url) {
        load.visible();
        clearHint();
        String origin = scope.source(url);
        source.setText(origin);
        requestControls(origin);
    }

    private void requestControls(String origin) {
        if (!load.beginControls()) return;
        int expected = load.generation();
        web.postVisualStateCallback(expected, new WebView.VisualStateCallback() {
            @Override public void onComplete(long requestId) { install(expected, origin, 0); }
        });
    }

    private void install(int expected, String origin, int attempt) {
        if (!load.current(expected)) return;
        // Read the latest route on each attempt, retaining only the approved
        // origin between callbacks. The script also checks location.href exactly.
        String url = web.getUrl();
        if (!scope.allows(url) || !origin.equals(scope.source(url))) {
            load.finishControls(expected, false);
            return;
        }
        web.evaluateJavascript(assets.script(scope, url), result -> {
            if (!load.current(expected)) return;
            if ("false".equals(result) && attempt < 3) {
                web.postDelayed(() -> install(expected, origin, attempt + 1), 150L << attempt);
            } else {
                load.finishControls(expected, "true".equals(result));
            }
        });
    }

    private void fail(String reason) {
        if (!load.fail()) return;
        capture.cancel(false);
        clearHint();
        if (!rendererGone) {
            web.stopLoading();
            web.setVisibility(GONE);
        }
        explanation.setText(reason);
        progress.setVisibility(INVISIBLE);
        problem.setVisibility(VISIBLE);
        // Never leave a failed, hidden page running. Release outside the WebView callback.
        if (!rendererGone) container.post(this::releaseWebView);
    }

    void start() {
        if (!load.active()) return;
        beginNavigation();
        problem.setVisibility(GONE);
        source.setText(scope.source(scope.startUrl));
        web.setVisibility(VISIBLE);
        web.loadUrl(scope.startUrl);
    }

    void requestBack(Runnable exit) {
        if (capture.cancelPending()) return;
        if (!load.active()) {
            exit.run();
            return;
        }
        String url = web.getUrl();
        if (url == null || !scope.allows(url)) {
            if (!navigateBack()) exit.run();
            return;
        }
        if (!load.beginBack()) return;
        int expected = load.generation();
        web.evaluateJavascript(assets.back, consumed -> {
            // A late reply must never close a new document, route or session.
            if (!load.finishBack(expected) || !url.equals(web.getUrl())) return;
            if ("false".equals(consumed) && !navigateBack()) exit.run();
        });
    }

    private boolean navigateBack() {
        if (!load.active() || !web.canGoBack()) return false;
        var history = web.copyBackForwardList();
        int previous = history.getCurrentIndex() - 1;
        if (previous < 0) return false;
        var entry = history.getItemAtIndex(previous);
        if (entry == null || !scope.allows(entry.getUrl())) return false;
        web.goBack();
        return true;
    }

    void pause() {
        if (!load.active()) return;
        capture.cancel(true);
        web.onPause();
    }
    void resume() { if (load.active()) web.onResume(); }

    void dispose() {
        capture.cancel(false);
        load.close();
        clearHint();
        releaseWebView();
    }

    private void releaseWebView() {
        WebView old = web;
        if (old == null) return;
        web = null;
        container.removeView(old);
        if (!rendererGone) {
            old.stopLoading();
            old.setWebChromeClient(null);
            old.setWebViewClient(new WebViewClient());
        }
        old.destroy();
    }
}

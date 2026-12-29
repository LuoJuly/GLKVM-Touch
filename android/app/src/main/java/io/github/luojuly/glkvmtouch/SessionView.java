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
    private final WebView web;
    private final LinearLayout problem;
    private final TextView explanation;
    private int generation;
    private boolean closed;
    private boolean failed;
    private boolean rendererGone;
    private boolean released;

    SessionView(MainActivity host, PageScope scope, ConsoleAssets assets) {
        this.scope = scope;
        this.assets = assets;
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
        source.setOnClickListener(v -> new android.app.AlertDialog.Builder(host)
                .setTitle("当前页面来源").setMessage(source.getText()).setPositiveButton("知道了", null).show());
        toolbar.addView(source, new LayoutParams(0, WRAP_CONTENT, 1));
        toolbar.addView(host.button("退出", host.tint, host.card, host::exitSession));
        container.addView(toolbar, MATCH_PARENT, WRAP_CONTENT);
        progress = new ProgressBar(host, null, android.R.attr.progressBarStyleHorizontal);
        container.addView(progress, MATCH_PARENT, host.dp(2));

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
        problem.addView(host.button("重新连接", host.card, host.ink, () -> host.retry(scope)));
        problem.setVisibility(GONE);
        container.addView(problem, new LayoutParams(MATCH_PARENT, 0, 1));
        configure(host);
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void configure(MainActivity host) {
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
                if (closed || failed) return;
                progress.setProgress(value);
                progress.setVisibility(value == 100 ? INVISIBLE : VISIBLE);
            }
            @Override public void onPermissionRequest(PermissionRequest request) { request.deny(); }
        });
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                if (closed || failed) return true;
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
                if (closed || failed) return;
                generation++;
                if (!scope.allows(url)) { fail("已拦截不受信任的页面。"); return; }
                source.setText(scope.source(url));
            }

            @Override public void onPageCommitVisible(WebView view, String url) {
                if (!closed && !failed && !scope.allows(url)) fail("当前页面来源未通过验证。");
            }

            @Override public void onPageFinished(WebView view, String url) {
                if (closed || failed || !scope.allows(url) || !url.equals(web.getUrl())) return;
                source.setText(scope.source(url));
                int expected = generation;
                web.postVisualStateCallback(expected, new WebView.VisualStateCallback() {
                    @Override public void onComplete(long requestId) { install(expected, url, 0); }
                });
            }

            @Override public void onReceivedSslError(WebView view, SslErrorHandler handler, SslError error) {
                handler.cancel();
                fail("HTTPS 证书未通过验证，已停止连接。请检查设备证书、访问地址和系统时间。");
            }

            @Override public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                if (!request.isForMainFrame()) return;
                fail(error.getErrorCode() == ERROR_FAILED_SSL_HANDSHAKE ?
                        "HTTPS 握手失败，请检查设备证书和系统时间。" : "无法打开页面，请检查网络或设备地址。");
            }

            @Override public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
                rendererGone = true;
                if (!closed) host.exitSession();
                return true;
            }
        });
    }

    private void install(int expected, String url, int attempt) {
        if (closed || failed || generation != expected || !scope.allows(url) || !url.equals(web.getUrl())) return;
        web.evaluateJavascript(assets.script(scope, url), result -> {
            if ("false".equals(result) && attempt < 3 && !closed && !failed && expected == generation) {
                web.postDelayed(() -> install(expected, url, attempt + 1), 150);
            }
        });
    }

    private void fail(String reason) {
        if (closed || failed) return;
        failed = true;
        generation++;
        web.stopLoading();
        web.setVisibility(GONE);
        explanation.setText(reason);
        progress.setVisibility(INVISIBLE);
        problem.setVisibility(VISIBLE);
        // Never leave a failed, hidden page running. Release outside the WebView callback.
        container.post(this::releaseWebView);
    }

    void start() {
        if (closed || released || failed) return;
        generation++;
        problem.setVisibility(GONE);
        source.setText(scope.source(scope.startUrl));
        web.setVisibility(VISIBLE);
        web.loadUrl(scope.startUrl);
    }

    boolean navigateBack() {
        if (closed || failed || !web.canGoBack()) return false;
        var history = web.copyBackForwardList();
        int previous = history.getCurrentIndex() - 1;
        if (previous < 0) return false;
        var entry = history.getItemAtIndex(previous);
        if (entry == null || !scope.allows(entry.getUrl())) return false;
        web.goBack();
        return true;
    }

    void pause() { if (!closed && !failed) web.onPause(); }
    void resume() { if (!closed && !failed) web.onResume(); }

    void dispose() {
        if (closed) return;
        closed = true;
        generation++;
        releaseWebView();
    }

    private void releaseWebView() {
        if (released) return;
        released = true;
        container.removeView(web);
        if (!rendererGone) {
            web.stopLoading();
            web.setWebChromeClient(null);
            web.setWebViewClient(new WebViewClient());
        }
        web.destroy();
    }
}

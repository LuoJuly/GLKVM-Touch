package io.github.luojuly.glkvmtouch;

import android.app.AlertDialog;
import android.graphics.Bitmap;
import android.graphics.Rect;
import android.view.PixelCopy;
import android.webkit.WebView;
import android.widget.ImageView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONException;

/** One user-initiated window copy. Keep the pixels entirely on the native side. */
final class DesktopCapture {
    private final MainActivity host;
    private final String frame;
    private int sequence;
    private WebView pending;
    private AlertDialog preview;
    private final FrameClipboard clipboard = new FrameClipboard();
    private final Runnable timeout = this::abort;

    DesktopCapture(MainActivity host, String frame) {
        this.host = host;
        this.frame = frame;
    }

    void start(WebView web) {
        if (pending != null || preview != null) return;
        pending = web;
        int ticket = ++sequence;
        web.postDelayed(timeout, 2000);
        web.evaluateJavascript(frame + "(true)", value -> {
            if (!current(ticket)) return;
            FrameCrop crop = parse(web, value);
            if (crop == null) {
                cancel(true);
                Toast.makeText(host, "请在识别到远程画面后截图", Toast.LENGTH_SHORT).show();
                return;
            }
            Rect area = windowArea(web, crop);
            web.postVisualStateCallback(ticket, new WebView.VisualStateCallback() {
                @Override public void onComplete(long requestId) {
                    if (!current(ticket)) return;
                    // Wait for the draw after the visual state callback to reach the window.
                    web.postOnAnimation(() -> web.postOnAnimation(() -> {
                        if (current(ticket)) copy(web, ticket, area, crop, value);
                    }));
                }
            });
        });
    }

    private static FrameCrop parse(WebView web, String value) {
        if (value == null || value.length() > 200) return null;
        try {
            JSONArray a = new JSONArray(value);
            if (a.length() != 4) return null;
            return FrameCrop.from(web.getWidth(), web.getHeight(), a.getDouble(0), a.getDouble(1),
                    a.getDouble(2), a.getDouble(3));
        } catch (JSONException ignored) { return null; }
    }

    private static Rect windowArea(WebView web, FrameCrop crop) {
        int[] origin = new int[2];
        web.getLocationInWindow(origin);
        Rect area = new Rect(crop.left, crop.top, crop.right, crop.bottom);
        area.offset(origin[0], origin[1]);
        return area;
    }

    private void copy(WebView web, int ticket, Rect area, FrameCrop crop, String bounds) {
        FrameCrop currentCrop = parse(web, bounds);
        if (!web.isShown() || !host.hasWindowFocus() || currentCrop == null ||
                !area.equals(windowArea(web, currentCrop))) {
            abort();
            return;
        }
        try {
            Bitmap bitmap = Bitmap.createBitmap(crop.outputWidth, crop.outputHeight, Bitmap.Config.ARGB_8888);
            PixelCopy.request(host.getWindow(), new Rect(area), bitmap, result -> {
                if (!current(ticket)) return;
                web.evaluateJavascript(frame + "(false)", after -> {
                    if (!current(ticket)) return;
                    clear();
                    FrameCrop end = parse(web, after);
                    if (result != PixelCopy.SUCCESS || end == null || !bounds.equals(after) ||
                            !area.equals(windowArea(web, end)) || !host.hasWindowFocus()) {
                        error();
                        return;
                    }
                    show(bitmap);
                });
            }, web.getHandler());
        } catch (IllegalArgumentException | IllegalStateException | OutOfMemoryError failure) {
            abort();
        }
    }

    private boolean current(int ticket) { return ticket == sequence && pending != null; }

    private void clear() {
        if (pending != null) pending.removeCallbacks(timeout);
        pending = null;
    }

    boolean cancelPending() {
        if (pending == null) return false;
        cancel(true);
        return true;
    }

    void cancel(boolean restore) {
        clipboard.cancel();
        if (pending != null && restore) pending.evaluateJavascript(frame + "(false)", null);
        clear();
        if (preview != null) preview.dismiss();
    }

    private void abort() {
        cancel(true);
        error();
    }

    private void error() {
        Toast.makeText(host, "未能截取画面，请等画面稳定后重试", Toast.LENGTH_SHORT).show();
    }

    private void show(Bitmap bitmap) {
        ImageView image = new ImageView(host);
        image.setScaleType(ImageView.ScaleType.FIT_CENTER);
        image.setAdjustViewBounds(true);
        image.setImageBitmap(bitmap);
        image.setContentDescription("远程画面截图");
        preview = new AlertDialog.Builder(host)
                .setTitle("截图预览  ·  " + bitmap.getWidth() + " × " + bitmap.getHeight())
                .setView(image)
                .setNegativeButton("取消", null)
                .setNeutralButton("复制图片", (dialog, which) -> clipboard.copy(host, bitmap))
                .setPositiveButton("保存 PNG", (dialog, which) -> host.saveFrame(bitmap))
                .setOnDismissListener(dialog -> preview = null)
                .show();
    }
}

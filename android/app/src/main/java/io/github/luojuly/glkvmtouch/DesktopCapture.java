package io.github.luojuly.glkvmtouch;

import android.app.AlertDialog;
import android.graphics.Bitmap;
import android.graphics.Rect;
import android.view.PixelCopy;
import android.webkit.WebView;
import android.widget.Button;
import android.widget.LinearLayout;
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
    private final FrameExport export = new FrameExport();
    private final Runnable timeout = this::abort;

    DesktopCapture(MainActivity host, String frame) {
        this.host = host;
        this.frame = frame;
    }

    void start(WebView web) {
        if (pending != null || preview != null) return;
        export.cancel();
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
        export.cancel();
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

    void show(Bitmap bitmap) {
        if (preview != null || host.isFinishing() || host.isDestroyed()) return;
        LinearLayout content = new LinearLayout(host);
        content.setOrientation(LinearLayout.VERTICAL);
        Button select = host.button("框选截图", host.ink, host.paper, () -> {});
        Button share = host.button("分享截图", host.ink, host.paper, () -> {});
        FramePreview image = new FramePreview(host, bitmap, view -> updateActions(view, select, share));
        select.setOnClickListener(v -> image.toggleSelection());
        share.setOnClickListener(v -> {
            if (image.selecting() || preview == null) return;
            preview.dismiss();
            export.share(host, image.image());
        });
        content.addView(image, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        LinearLayout actions = new LinearLayout(host);
        actions.addView(select, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        LinearLayout.LayoutParams shareLayout = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1);
        shareLayout.setMarginStart(host.dp(8));
        actions.addView(share, shareLayout);
        Button ocr = host.button("取字", host.ink, host.paper, () -> {});
        ocr.setOnClickListener(v -> {
            if (preview == null || image.selecting()) return;
            AlertDialog owner = preview;
            ocr.setEnabled(false);
            ocr.setText("识别中…");
            var recognizer = com.google.mlkit.vision.text.TextRecognition.getClient(
                    new com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions.Builder().build());
            recognizer.process(com.google.mlkit.vision.common.InputImage.fromBitmap(image.image(), 0))
                    .addOnCompleteListener(task -> {
                        recognizer.close();
                        if (owner != preview || !owner.isShowing() || host.isDestroyed()) return;
                        ocr.setEnabled(true);
                        ocr.setText("取字");
                        String value = task.isSuccessful() ? task.getResult().getText() : "";
                        if (value.isEmpty()) {
                            Toast.makeText(host, task.isSuccessful() ? "未识别到文字" : "本机识别失败", Toast.LENGTH_SHORT).show();
                            return;
                        }
                        android.widget.EditText text = new android.widget.EditText(host);
                        text.setImportantForAutofill(android.view.View.IMPORTANT_FOR_AUTOFILL_NO);
                        text.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE
                                | android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
                        text.setMaxLines(10);
                        text.setText(value);
                        new AlertDialog.Builder(host).setTitle("识别文字 · 可编辑").setView(text)
                                .setNegativeButton("关闭", null).setPositiveButton("复制文字", (d,w) ->
                                host.getSystemService(android.content.ClipboardManager.class).setPrimaryClip(
                                        android.content.ClipData.newPlainText("GLKVM", text.getText().toString()))).show();
                    });
        });
        actions.addView(ocr, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        content.addView(actions, LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        preview = new AlertDialog.Builder(host)
                .setTitle("截图预览")
                .setView(content)
                .setNegativeButton("取消", null)
                .setNeutralButton("复制图片", (dialog, which) -> {
                    if (!image.selecting()) export.copy(host, image.image());
                })
                .setPositiveButton("保存 PNG", null)
                .setOnDismissListener(dialog -> preview = null)
                .show();
        preview.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
            if (image.selecting()) {
                try { image.apply(); }
                catch (OutOfMemoryError failure) {
                    Toast.makeText(host, "内存不足，请尝试较小的选区", Toast.LENGTH_SHORT).show();
                }
            } else {
                preview.dismiss();
                host.saveFrame(image.image());
            }
        });
        updateActions(image, select, share);
    }

    private void updateActions(FramePreview image, Button select, Button share) {
        if (preview == null) return;
        boolean editing = image.selecting();
        Bitmap current = image.image();
        preview.setTitle(editing ? "拖动框选区域" : (image.cropped() ? "选区" : "截图预览")
                + "  ·  " + current.getWidth() + " × " + current.getHeight());
        select.setText(editing ? "取消框选" : image.cropped() ? "恢复完整截图" : "框选截图");
        share.setVisibility(editing ? Button.GONE : Button.VISIBLE);
        share.setText(image.cropped() ? "分享选区" : "分享截图");
        preview.getButton(AlertDialog.BUTTON_NEUTRAL).setEnabled(!editing);
        Button save = preview.getButton(AlertDialog.BUTTON_POSITIVE);
        save.setText(editing ? "裁切" : "保存 PNG");
        save.setEnabled(!editing || image.canApply());
    }
}

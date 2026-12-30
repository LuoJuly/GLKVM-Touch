package io.github.luojuly.glkvmtouch;

import android.content.ClipData;
import android.content.ClipDescription;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PersistableBundle;
import android.widget.Toast;

import java.io.File;
import java.io.IOException;
import java.util.concurrent.Executor;
import java.util.concurrent.Executors;

/** Encode off the UI thread. Discard stale requests before granting access to the image. */
final class FrameExport {
    private static final Executor IO = Executors.newSingleThreadExecutor(r -> new Thread(r, "GLKVM-Export"));
    private static final Handler UI = new Handler(Looper.getMainLooper());
    private int generation;

    static void scheduleCleanup(FrameCache cache) {
        IO.execute(() -> cache.clean(null, System.currentTimeMillis()));
    }

    void cancel() { generation++; }

    void copy(Context context, Bitmap bitmap) {
        encode(context.getApplicationContext(), bitmap, null);
    }

    void share(MainActivity host, Bitmap bitmap) {
        encode(host.getApplicationContext(), bitmap, host);
    }

    private void encode(Context app, Bitmap bitmap, MainActivity shareHost) {
        FrameCache cache = new FrameCache(app.getCacheDir());
        int ticket = ++generation;
        IO.execute(() -> {
            try {
                FrameCache.Writer writer = out -> bitmap.compress(Bitmap.CompressFormat.PNG, 100, out);
                File file = shareHost == null ? cache.encode(writer) : cache.encodeShare(writer);
                UI.post(() -> publish(app, cache, file, ticket, shareHost));
            } catch (IOException | RuntimeException | OutOfMemoryError failed) {
                UI.post(() -> { if (generation == ticket) error(app, shareHost != null); });
            }
        });
    }

    private void publish(Context app, FrameCache cache, File file, int ticket, MainActivity shareHost) {
        if (ticket != generation || (shareHost != null && (shareHost.isFinishing() || shareHost.isDestroyed()))) {
            IO.execute(file::delete);
            return;
        }
        Uri uri = new Uri.Builder().scheme("content").authority(app.getPackageName() + ".frames")
                .appendPath(file.getName()).build();
        try {
            ClipData clip = ClipData.newUri(app.getContentResolver(), "GLKVM 截图", uri);
            PersistableBundle extras = new PersistableBundle();
            extras.putBoolean(Build.VERSION.SDK_INT >= 33 ? ClipDescription.EXTRA_IS_SENSITIVE
                    : "android.content.extra.IS_SENSITIVE", true);
            clip.getDescription().setExtras(extras);
            if (shareHost != null) {
                Intent send = new Intent(Intent.ACTION_SEND).setType("image/png")
                        .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                send.setClipData(clip);
                shareHost.startActivity(Intent.createChooser(send, "分享截图"));
                UI.postDelayed(() -> scheduleCleanup(cache), FrameCache.SHARE_LIFETIME_MS);
                return;
            }
            app.getSystemService(ClipboardManager.class).setPrimaryClip(clip);
        } catch (RuntimeException failed) {
            IO.execute(file::delete);
            error(app, shareHost != null);
            return;
        }
        IO.execute(() -> cache.clean(file, System.currentTimeMillis()));
        UI.postDelayed(() -> scheduleCleanup(cache), FrameCache.LIFETIME_MS);
        if (Build.VERSION.SDK_INT < 33) {
            Toast.makeText(app, "图片已复制", Toast.LENGTH_SHORT).show();
        }
    }

    private static void error(Context app, boolean sharing) {
        Toast.makeText(app, (sharing ? "分享" : "复制") + "图片失败，请重试或选择保存 PNG", Toast.LENGTH_SHORT).show();
    }
}

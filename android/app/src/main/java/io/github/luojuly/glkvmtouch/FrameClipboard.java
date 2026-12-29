package io.github.luojuly.glkvmtouch;

import android.content.ClipData;
import android.content.ClipDescription;
import android.content.ClipboardManager;
import android.content.Context;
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

/** Encode off the UI thread. Only a still-active preview request can replace the clipboard. */
final class FrameClipboard {
    private static final Executor IO = Executors.newSingleThreadExecutor(r -> new Thread(r, "GLKVM-Clipboard"));
    private static final Handler UI = new Handler(Looper.getMainLooper());
    private int generation;

    static void scheduleCleanup(FrameCache cache) {
        IO.execute(() -> cache.clean(null, System.currentTimeMillis()));
    }

    void cancel() { generation++; }

    void copy(Context context, Bitmap bitmap) {
        Context app = context.getApplicationContext();
        FrameCache cache = new FrameCache(app.getCacheDir());
        int ticket = ++generation;
        IO.execute(() -> {
            try {
                File file = cache.encode(out -> bitmap.compress(Bitmap.CompressFormat.PNG, 100, out));
                UI.post(() -> publish(app, cache, file, ticket));
            } catch (IOException | RuntimeException | OutOfMemoryError failed) {
                UI.post(() -> { if (generation == ticket) error(app); });
            }
        });
    }

    private void publish(Context app, FrameCache cache, File file, int ticket) {
        if (ticket != generation) {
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
            app.getSystemService(ClipboardManager.class).setPrimaryClip(clip);
        } catch (RuntimeException failed) {
            IO.execute(file::delete);
            error(app);
            return;
        }
        IO.execute(() -> cache.clean(file, System.currentTimeMillis()));
        UI.postDelayed(() -> scheduleCleanup(cache), FrameCache.LIFETIME_MS);
        if (Build.VERSION.SDK_INT < 33) {
            Toast.makeText(app, "图片已复制", Toast.LENGTH_SHORT).show();
        }
    }

    private static void error(Context app) {
        Toast.makeText(app, "复制图片失败，请重试或选择保存 PNG", Toast.LENGTH_SHORT).show();
    }
}

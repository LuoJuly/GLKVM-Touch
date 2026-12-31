package io.github.luojuly.glkvmtouch;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.MotionEvent;
import android.widget.ImageView;
import java.util.function.Consumer;

/** Selection stays local to the preview. Only an explicit crop changes the export bitmap. */
// The host uses the platform Activity and theme. AppCompat is only a transitive ML Kit dependency.
@android.annotation.SuppressLint({"ViewConstructor","AppCompatCustomView"})
final class FramePreview extends ImageView {
    private final Bitmap original;
    private final Paint border = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF frame = new RectF();
    private final RectF box = new RectF();
    private final Consumer<FramePreview> refresh;
    private Bitmap current;
    private boolean selecting, dragging;
    private float startX, startY;

    FramePreview(MainActivity host, Bitmap bitmap, Consumer<FramePreview> refresh) {
        super(host);
        this.refresh = refresh;
        original = current = bitmap;
        setScaleType(ScaleType.FIT_CENTER);
        setAdjustViewBounds(true);
        setImageBitmap(bitmap);
        setContentDescription("远程画面截图");
        border.setStyle(Paint.Style.STROKE);
        border.setStrokeWidth(host.dp(2));
        border.setColor(0xFFFFFFFF);
        border.setShadowLayer(host.dp(2), 0, 0, 0xCC000000);
    }

    Bitmap image() { return current; }
    boolean cropped() { return current != original; }
    boolean selecting() { return selecting; }
    boolean canApply() { return selecting && !dragging && !box.isEmpty(); }

    void toggleSelection() {
        if (cropped()) {
            current = original;
            setImageBitmap(current);
        } else {
            selecting = !selecting;
        }
        resetBox();
    }

    void apply() {
        if (!canApply()) return;
        FrameCrop crop = FrameCrop.selection(original.getWidth(), original.getHeight(),
                (box.left - frame.left) / frame.width(), (box.top - frame.top) / frame.height(),
                (box.right - frame.left) / frame.width(), (box.bottom - frame.top) / frame.height());
        if (crop == null) return;
        current = Bitmap.createBitmap(original, crop.left, crop.top,
                crop.right - crop.left, crop.bottom - crop.top);
        selecting = false;
        setImageBitmap(current);
        resetBox();
    }

    private void resetBox() {
        dragging = false;
        box.setEmpty();
        setClickable(selecting);
        setContentDescription(selecting ? "拖动框选，轻点清除选区" : cropped() ? "选区截图" : "远程画面截图");
        invalidate();
        refresh.accept(this);
    }

    @Override public boolean performClick() {
        if (!selecting) return super.performClick();
        resetBox();
        super.performClick();
        return true;
    }

    @Override protected void onSizeChanged(int w, int h, int oldW, int oldH) {
        super.onSizeChanged(w, h, oldW, oldH);
        if (selecting) resetBox();
    }

    @Override protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        if (!selecting || box.isEmpty()) return;
        canvas.save();
        canvas.clipRect(frame);
        canvas.clipOutRect(box);
        canvas.drawColor(0x99000000);
        canvas.restore();
        canvas.drawRect(box, border);
    }

    @Override public boolean onTouchEvent(MotionEvent event) {
        if (!selecting) return super.onTouchEvent(event);
        int action = event.getActionMasked();
        if (event.getPointerCount() != 1 || action == MotionEvent.ACTION_CANCEL) {
            resetBox();
            return true;
        }
        if (action == MotionEvent.ACTION_DOWN) {
            resetBox();
            frame.set(getDrawable().getBounds());
            getImageMatrix().mapRect(frame);
            frame.offset(getPaddingLeft(), getPaddingTop());
            startX = event.getX();
            startY = event.getY();
            dragging = frame.contains(startX, startY);
        } else if (dragging && (action == MotionEvent.ACTION_MOVE || action == MotionEvent.ACTION_UP)) {
            float x = Math.max(frame.left, Math.min(frame.right, event.getX()));
            float y = Math.max(frame.top, Math.min(frame.bottom, event.getY()));
            box.set(startX, startY, x, y);
            box.sort();
            invalidate();
            if (action == MotionEvent.ACTION_UP) {
                dragging = false;
                if (box.isEmpty()) performClick();
                else refresh.accept(this);
            }
        }
        return true;
    }
}

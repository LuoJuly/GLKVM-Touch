package io.github.luojuly.glkvmtouch;

/** Capture bounds in the WebView, or selection bounds in an already captured bitmap. */
final class FrameCrop {
    final int left, top, right, bottom, outputWidth, outputHeight;

    private FrameCrop(int left, int top, int right, int bottom) {
        this.left = left;
        this.top = top;
        this.right = right;
        this.bottom = bottom;
        int width = right - left, height = bottom - top;
        double scale = Math.min(1, Math.min(2048.0 / Math.max(width, height),
                Math.sqrt(2097152.0 / width / height)));
        outputWidth = Math.max(1, (int) (width * scale));
        outputHeight = Math.max(1, (int) (height * scale));
    }

    // Like SnapshotSelection on iOS, keep every pixel touched by the selection.
    static FrameCrop selection(int width, int height, double x0, double y0, double x1, double y1) {
        if (width <= 0 || height <= 0 || !Double.isFinite(x0) || !Double.isFinite(y0)
                || !Double.isFinite(x1) || !Double.isFinite(y1)) return null;
        double x = Math.max(0, Math.min(x0, x1)), y = Math.max(0, Math.min(y0, y1));
        double endX = Math.min(1, Math.max(x0, x1)), endY = Math.min(1, Math.max(y0, y1));
        if (endX <= x || endY <= y) return null;
        return new FrameCrop((int) Math.floor(width * x), (int) Math.floor(height * y),
                (int) Math.ceil(width * endX), (int) Math.ceil(height * endY));
    }

    // Round capture bounds inward to exclude content outside the remote desktop.
    static FrameCrop from(int width, int height, double x, double y, double w, double h) {
        if (width <= 0 || height <= 0 || !(x >= 0 && y >= 0 && w > 0 && h > 0 &&
                x + w <= 1 && y + h <= 1)) return null;
        int left = (int) Math.ceil(width * x), top = (int) Math.ceil(height * y);
        int right = (int) Math.floor(width * (x + w)), bottom = (int) Math.floor(height * (y + h));
        if (right - left < 2 || bottom - top < 2) return null;
        return new FrameCrop(left, top, right, bottom);
    }
}

package io.github.luojuly.glkvmtouch;

/** Inward-rounded visible desktop, relative to the WebView, never to the whole screen. */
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

    static FrameCrop from(int width, int height, double x, double y, double w, double h) {
        if (width <= 0 || height <= 0 || !(x >= 0 && y >= 0 && w > 0 && h > 0 &&
                x + w <= 1 && y + h <= 1)) return null;
        int left = (int) Math.ceil(width * x), top = (int) Math.ceil(height * y);
        int right = (int) Math.floor(width * (x + w)), bottom = (int) Math.floor(height * (y + h));
        if (right - left < 2 || bottom - top < 2) return null;
        return new FrameCrop(left, top, right, bottom);
    }
}

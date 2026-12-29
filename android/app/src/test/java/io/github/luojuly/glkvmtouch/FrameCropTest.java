package io.github.luojuly.glkvmtouch;

import org.junit.Test;
import static org.junit.Assert.*;

public class FrameCropTest {
    @Test public void removesLetterboxingWithoutScalingOrdinaryFrames() {
        FrameCrop frame = FrameCrop.from(1280, 2560, 0, .359375, 1, .28125);
        assertEquals(920, frame.top);
        assertEquals(1640, frame.bottom);
        assertEquals(1280, frame.outputWidth);
        assertEquals(720, frame.outputHeight);
    }

    @Test public void fractionalBoundsRoundInward() {
        FrameCrop frame = FrameCrop.from(1001, 713, .125, .25, .75, .5);
        assertEquals(126, frame.left);
        assertEquals(875, frame.right);
        assertEquals(179, frame.top);
        assertEquals(534, frame.bottom);
    }

    @Test public void rejectsNonFiniteOffscreenAndEmptyFrames() {
        assertNull(FrameCrop.from(100, 100, 0, 0, Double.NaN, .5));
        assertNull(FrameCrop.from(100, 100, 0, 0, 1, Double.POSITIVE_INFINITY));
        assertNull(FrameCrop.from(100, 100, -.1, 0, 1, 1));
        assertNull(FrameCrop.from(100, 100, 0, .5, 1, .51));
        assertNull(FrameCrop.from(100, 100, 0, 0, .001, 1));
        assertNull(FrameCrop.from(0, 100, 0, 0, 1, 1));
    }

    @Test public void largeScreensStayWithinBitmapBudgetAndPreserveAspect() {
        for (int height : new int[]{1080, 2160, 3840, 5120}) {
            FrameCrop frame = FrameCrop.from(3840, height, 0, 0, 1, 1);
            assertTrue(frame.outputWidth <= 2048 && frame.outputHeight <= 2048);
            assertTrue(frame.outputWidth * frame.outputHeight <= 2097152);
            assertEquals(3840.0 / height, (double) frame.outputWidth / frame.outputHeight, .005);
        }
    }
}

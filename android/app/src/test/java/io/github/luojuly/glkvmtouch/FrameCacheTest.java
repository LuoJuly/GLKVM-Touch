package io.github.luojuly.glkvmtouch;

import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;

import static org.junit.Assert.*;

public class FrameCacheTest {
    @Rule public final TemporaryFolder temp = new TemporaryFolder();

    private static File write(FrameCache cache, int value) throws IOException {
        return cache.encode(out -> { out.write(value); return true; });
    }

    @Test public void replacementHasANewUriAndRetiresOnlyOlderClips() throws IOException {
        FrameCache cache = new FrameCache(temp.getRoot());
        File first = write(cache, 1);
        File unrelated = new File(first.getParentFile(), "unrelated.png");
        assertTrue(unrelated.createNewFile());
        File second = write(cache, 2);
        assertNotEquals(first.getName(), second.getName());
        long now = Math.max(first.lastModified(), second.lastModified());
        assertEquals(first, cache.resolve("/" + first.getName(), now));
        cache.clean(second, now);
        assertNull(cache.resolve("/" + first.getName(), now));
        assertEquals(second, cache.resolve("/" + second.getName(), now));
        assertArrayEquals(new byte[]{2}, Files.readAllBytes(second.toPath()));
        assertTrue(unrelated.isFile());
    }

    @Test public void onlyAnExactEncodedPathCanResolve() throws IOException {
        FrameCache cache = new FrameCache(temp.getRoot());
        File file = write(cache, 7);
        String name = file.getName();
        for (String path : new String[]{null, "", "/", name, "//"+name, "/../"+name,
                "/%2e%2e/"+name, "/sub/"+name, "/"+name+"/", "/"+name+"?copy",
                "/"+name+"%00", "/"+name+"\\other", "/"+name.toUpperCase(), "/not-a-clip.png"}) {
            assertNull(path, cache.resolve(path, file.lastModified()));
        }
    }

    @Test public void expiryIsEnforcedEvenIfCleanupWasNotRunning() throws IOException {
        FrameCache cache = new FrameCache(temp.getRoot());
        File file = write(cache, 3);
        String path = "/" + file.getName();
        long created = file.lastModified();
        long expiry = created + FrameCache.LIFETIME_MS;
        FrameCache restarted = new FrameCache(temp.getRoot());
        assertNull(restarted.resolve(path, created - 1));
        restarted.clean(null, expiry - 1);
        assertEquals(file, restarted.resolve(path, expiry - 1));
        assertNull(restarted.resolve(path, expiry));
        restarted.clean(null, expiry);
        assertFalse(file.exists());
    }

    @Test public void partialWritesNeverReplaceTheLastGoodClip() throws IOException {
        FrameCache cache = new FrameCache(temp.getRoot());
        File good = write(cache, 4);
        assertThrows(IOException.class, () -> cache.encode(out -> { out.write(5); return false; }));
        assertThrows(IOException.class, () -> cache.encode(out -> { throw new IOException("full"); }));
        assertThrows(IllegalStateException.class, () -> cache.encode(out -> { throw new IllegalStateException(); }));
        assertArrayEquals(new File[]{good}, good.getParentFile().listFiles());
    }
}

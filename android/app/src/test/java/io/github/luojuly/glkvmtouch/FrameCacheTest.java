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

    @Test public void sharingDoesNotChangeTheClipboardAndReplacementKeepsActiveShares() throws IOException {
        FrameCache cache = new FrameCache(temp.getRoot());
        File clip = write(cache, 1);
        File first = cache.encodeShare(out -> { out.write(2); return true; });
        File second = cache.encodeShare(out -> { out.write(3); return true; });
        assertNotEquals(first, second);
        assertArrayEquals(new byte[]{1}, Files.readAllBytes(clip.toPath()));
        File next = write(cache, 4);
        long now = next.lastModified();
        cache.clean(next, now);
        assertFalse(clip.exists());
        assertEquals(first, cache.resolve("/" + first.getName(), now));
        assertEquals(second, cache.resolve("/" + second.getName(), now));
        assertArrayEquals(new byte[]{2}, Files.readAllBytes(first.toPath()));
        assertArrayEquals(new byte[]{3}, Files.readAllBytes(second.toPath()));
    }

    @Test public void sharingExpiresIndependentlyAndRejectsNestedPaths() throws IOException {
        FrameCache cache = new FrameCache(temp.getRoot());
        File clip = write(cache, 1);
        File share = cache.encodeShare(out -> { out.write(2); return true; });
        long expiry = share.lastModified() + FrameCache.SHARE_LIFETIME_MS;
        String path = "/" + share.getName();
        assertEquals(share, cache.resolve(path, expiry - 1));
        assertNull(cache.resolve("/share-" + share.getName(), expiry - 1));
        assertNull(cache.resolve("/share-../" + clip.getName(), expiry - 1));
        assertNull(cache.resolve(path, expiry));
        cache.clean(null, expiry);
        assertFalse(share.exists());
        assertEquals(clip, cache.resolve("/" + clip.getName(), expiry));
    }

    @Test public void failedShareRemovesPartialFileOnly() throws IOException {
        FrameCache cache = new FrameCache(temp.getRoot());
        File clip = write(cache, 1);
        assertThrows(IOException.class, () -> cache.encodeShare(out -> { out.write(2); return false; }));
        assertArrayEquals(new File[]{clip}, clip.getParentFile().listFiles());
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

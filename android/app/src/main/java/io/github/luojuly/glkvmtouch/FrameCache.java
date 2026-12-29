package io.github.luojuly.glkvmtouch;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.util.UUID;
import java.util.regex.Pattern;

/** Private, short-lived PNGs for explicit clipboard actions. Never reuse a previous URI. */
final class FrameCache {
    static final long LIFETIME_MS = 60 * 60 * 1000L;
    private static final Pattern NAME = Pattern.compile(
            "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.png");
    private final File directory;

    FrameCache(File cache) { directory = new File(cache, "clipboard-frames"); }

    interface Writer { boolean write(OutputStream out) throws IOException; }

    File encode(Writer writer) throws IOException {
        Files.createDirectories(directory.toPath());
        File file = new File(directory, UUID.randomUUID() + ".png");
        if (!file.createNewFile()) throw new IOException("Cannot create screenshot");
        try (OutputStream out = new FileOutputStream(file)) {
            if (!writer.write(out)) throw new IOException("PNG encoding failed");
        } catch (IOException | RuntimeException | OutOfMemoryError failure) {
            file.delete();
            throw failure;
        }
        return file;
    }

    File resolve(String encodedPath, long now) {
        if (encodedPath == null || !encodedPath.startsWith("/")) return null;
        String name = encodedPath.substring(1);
        if (!NAME.matcher(name).matches()) return null;
        File file = new File(directory, name);
        if (!Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS) || expired(file, now)) return null;
        return file;
    }

    private boolean expired(File file, long now) {
        long modified = file.lastModified();
        return modified <= 0 || modified > now || now - modified >= LIFETIME_MS;
    }

    // With a replacement, retire the previous clips only after setPrimaryClip succeeds.
    void clean(File replacement, long now) {
        File[] files = directory.listFiles();
        if (files == null) return;
        for (File file : files) {
            if (!NAME.matcher(file.getName()).matches()) continue;
            if (replacement != null ? !file.equals(replacement) : expired(file, now)) file.delete();
        }
    }
}

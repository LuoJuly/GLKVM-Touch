package io.github.luojuly.glkvmtouch;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;

import java.io.File;
import java.io.FileNotFoundException;
import java.util.ArrayList;

/** Only Android's per-URI grants can expose one read-only screenshot to a paste or share target. */
public final class FrameProvider extends ContentProvider {
    private static final String[] COLUMNS = {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
    private FrameCache cache;

    @Override public boolean onCreate() {
        cache = new FrameCache(getContext().getCacheDir());
        FrameExport.scheduleCleanup(cache);
        return true;
    }

    private File resolve(Uri uri) {
        if (uri.getEncodedQuery() != null || uri.getEncodedFragment() != null) return null;
        return cache.resolve(uri.getEncodedPath(), System.currentTimeMillis());
    }

    @Override public String getType(Uri uri) {
        return resolve(uri) == null ? null : "image/png";
    }

    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) {
        File file = resolve(uri);
        ArrayList<String> columns = new ArrayList<>();
        for (String name : projection == null ? COLUMNS : projection) {
            if (OpenableColumns.DISPLAY_NAME.equals(name) || OpenableColumns.SIZE.equals(name)) columns.add(name);
        }
        MatrixCursor cursor = new MatrixCursor(columns.toArray(new String[0]), 1);
        if (file != null) {
            MatrixCursor.RowBuilder row = cursor.newRow();
            for (String name : columns) {
                row.add(OpenableColumns.DISPLAY_NAME.equals(name) ? "GLKVM.png" : file.length());
            }
        }
        return cursor;
    }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        File file = resolve(uri);
        if (file == null || !"r".equals(mode)) throw new FileNotFoundException("Screenshot unavailable");
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
    }

    @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String where, String[] args) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues values, String where, String[] args) {
        throw new UnsupportedOperationException();
    }
}

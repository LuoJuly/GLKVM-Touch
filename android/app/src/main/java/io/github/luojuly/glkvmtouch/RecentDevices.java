package io.github.luojuly.glkvmtouch;

import java.util.ArrayList;
import java.util.List;

/** Persist only canonical LAN origins, optional display names, and explicit pin choices. */
final class RecentDevices {
    static final int LIMIT = 10;
    static final int MAX_NAME = 24;

    static final class Entry {
        final String url;
        final String alias;
        final boolean pinned;

        private Entry(PageScope scope, String alias, boolean pinned) {
            this.url = scope.startUrl;
            this.alias = cleanName(alias);
            this.pinned = pinned;
        }

        String address() { return url.substring(8, url.length() - 1); }
        String title() { return alias.isEmpty() ? address() : alias; }
    }

    private final ArrayList<Entry> recent = new ArrayList<>();

    static String cleanName(String input) {
        if (input == null) return "";
        String value = input.replaceAll("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]", "").trim();
        return value.codePointCount(0, value.length()) <= MAX_NAME ? value :
                value.substring(0, value.offsetByCodePoints(0, MAX_NAME));
    }

    private int index(String canonical) {
        for (int i = 0; i < recent.size(); i++) {
            if (recent.get(i).url.equals(canonical)) return i;
        }
        return -1;
    }

    void restore(String address, String alias, boolean pinned) {
        PageScope target = PageScope.local(address);
        if (target == null || recent.size() >= LIMIT || index(target.startUrl) != -1) return;
        recent.add(new Entry(target, alias, pinned));
    }

    boolean visit(PageScope target) {
        if (target == null || target.mode != PageScope.Mode.LOCAL) return false;
        int current = index(target.startUrl);
        Entry entry = current >= 0 ? recent.remove(current) : new Entry(target, "", false);
        if (recent.size() >= LIMIT) {
            int oldest = recent.size() - 1;
            while (oldest >= 0 && recent.get(oldest).pinned) oldest--;
            if (oldest < 0) return false;
            recent.remove(oldest);
        }
        recent.add(0, entry);
        return true;
    }

    void update(String canonical, String alias, boolean pinned) {
        int index = index(canonical);
        if (index < 0) return;
        recent.set(index, new Entry(PageScope.local(canonical), alias, pinned));
    }

    void remove(String canonical) {
        int index = index(canonical);
        if (index >= 0) recent.remove(index);
    }

    List<Entry> chronological() { return new ArrayList<>(recent); }

    List<Entry> displayed() {
        ArrayList<Entry> rows = new ArrayList<>();
        for (Entry entry : recent) if (entry.pinned) rows.add(entry);
        for (Entry entry : recent) if (!entry.pinned) rows.add(entry);
        return rows;
    }
}

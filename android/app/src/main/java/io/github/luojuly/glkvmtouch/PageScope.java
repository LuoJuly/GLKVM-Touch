package io.github.luojuly.glkvmtouch;

import java.net.URI;
import java.net.URISyntaxException;
import java.util.Locale;

/** Immutable trust boundary for one native WebView, discarded on exit. */
final class PageScope {
    static final String PRACTICE = "https://appassets.androidplatform.net/practice.html";
    static final String CLOUD = "https://glkvm.cn/";
    enum Mode { LOCAL, CLOUD, PRACTICE }

    final Mode mode;
    final String startUrl;

    private PageScope(Mode mode, String url) {
        this.mode = mode;
        this.startUrl = url;
    }

    static PageScope cloud() { return new PageScope(Mode.CLOUD, CLOUD); }
    static PageScope practice() { return new PageScope(Mode.PRACTICE, PRACTICE); }

    static PageScope local(String input) {
        if (input == null) return null;
        String address = input.trim();
        if (!address.regionMatches(true, 0, "https://", 0, 8)) address = "https://" + address;
        URI url = parse(address);
        if (url == null || url.getRawQuery() != null || url.getRawFragment() != null ||
                !(url.getRawPath().isEmpty() || "/".equals(url.getRawPath())) ||
                !privateHost(url.getHost().toLowerCase(Locale.ROOT))) return null;
        return new PageScope(Mode.LOCAL, origin(url) + "/");
    }

    private static boolean privateHost(String host) {
        if (host.endsWith(".local") && host.length() > 6) return true;
        String[] parts = host.split("\\.", -1);
        if (parts.length != 4) return false;
        for (String part : parts) {
            if (!part.matches("0|[1-9][0-9]{0,2}") || Integer.parseInt(part) > 255) return false;
        }
        int first = Integer.parseInt(parts[0]);
        int second = Integer.parseInt(parts[1]);
        return first == 10 || (first == 192 && second == 168) || (first == 172 && second >= 16 && second <= 31);
    }

    private static URI parse(String raw) {
        if (raw == null || raw.length() > 32768 || raw.contains("\\")) return null;
        try {
            URI url = new URI(raw);
            String host = url.getHost();
            int port = url.getPort();
            if (!"https".equalsIgnoreCase(url.getScheme()) || host == null || host.length() > 253 ||
                    url.getRawUserInfo() != null || !host.matches("[A-Za-z0-9.-]+") ||
                    host.endsWith(".") || host.contains("..") || host.startsWith(".") ||
                    port == 0 || port > 65535) return null;
            String authority = host + (port == -1 ? "" : ":" + port);
            // No escaped, ambiguous or non-canonical authorities.
            if (!authority.equalsIgnoreCase(url.getRawAuthority())) return null;
            return url;
        } catch (URISyntaxException e) {
            return null;
        }
    }

    private static String origin(URI url) {
        int port = url.getPort();
        return "https://" + url.getHost().toLowerCase(Locale.ROOT) +
                ((port == -1 || port == 443) ? "" : ":" + port);
    }

    boolean allows(String raw) {
        if (mode == Mode.PRACTICE) return PRACTICE.equals(raw);
        URI url = parse(raw);
        if (url == null) return false;
        if (mode == Mode.LOCAL) return startUrl.equals(origin(url) + "/");
        if (url.getPort() != -1 && url.getPort() != 443) return false;
        String host = url.getHost().toLowerCase(Locale.ROOT);
        for (String domain : new String[] {"glkvm.cn", "gl-inet.cn", "astrowarp.cn"}) {
            if (host.equals(domain) || host.endsWith("." + domain)) return true;
        }
        return false;
    }

    // SPA login flows can change the path, query or fragment without loading
    // another document. Never carry an install across two different origins.
    boolean sameSource(String callback, String current) {
        return allows(callback) && allows(current) && source(callback).equals(source(current));
    }

    String source(String raw) {
        if (!allows(raw)) throw new IllegalArgumentException("Untrusted page");
        if (mode == Mode.PRACTICE) return "本机练习";
        return origin(parse(raw));
    }
}

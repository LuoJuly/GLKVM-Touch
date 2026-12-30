package io.github.luojuly.glkvmtouch;

import java.io.IOException;
import java.io.InputStream;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.net.Socket;
import java.net.SocketException;
import java.net.SocketTimeoutException;
import java.net.URI;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.security.cert.CertificateException;

import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLPeerUnverifiedException;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;

/** One saved origin, one HEAD. No WebView session, cookie jar, redirects or auth challenges. */
final class SavedDeviceProbe {
    enum Result {
        REACHABLE("可达"), UNREACHABLE("暂不可达"), UNTRUSTED("证书未通过"), UNKNOWN("状态未知");
        final String label;
        Result(String label) { this.label = label; }
    }

    private final Socket transport = new Socket(Proxy.NO_PROXY);

    void cancel() {
        try { transport.close(); } catch (IOException ignored) { }
    }

    Result check(String address) {
        PageScope scope = PageScope.local(address);
        if (scope == null || transport.isClosed()) return Result.UNKNOWN;
        URI origin = URI.create(scope.startUrl);
        int port = origin.getPort() < 0 ? 443 : origin.getPort();
        try (Socket raw = transport) {
            raw.connect(new InetSocketAddress(origin.getHost(), port), 4000);
            raw.setSoTimeout(4000);
            SSLSocketFactory factory = (SSLSocketFactory) SSLSocketFactory.getDefault();
            try (SSLSocket tls = (SSLSocket) factory.createSocket(raw, origin.getHost(), port, true)) {
                SSLParameters params = tls.getSSLParameters();
                params.setEndpointIdentificationAlgorithm("HTTPS");
                tls.setSSLParameters(params);
                tls.setSoTimeout(4000);
                tls.startHandshake();
                tls.getOutputStream().write(request(scope));
                return response(tls.getInputStream());
            }
        } catch (IOException failure) {
            return classify(failure);
        } catch (SecurityException denied) {
            return Result.UNKNOWN;
        }
    }

    static byte[] request(PageScope scope) {
        if (scope.mode != PageScope.Mode.LOCAL) throw new IllegalArgumentException("Local devices only");
        return ("HEAD / HTTP/1.1\r\nHost: " + URI.create(scope.startUrl).getRawAuthority()
                + "\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.US_ASCII);
    }

    // Only the status prefix matters. Even 401 and 405 prove that HTTPS responded.
    static Result response(InputStream in) throws IOException {
        byte[] prefix = new byte[13];
        for (int i = 0; i < prefix.length; i++) {
            int next = in.read();
            if (next < 0) return Result.UNKNOWN;
            prefix[i] = (byte) next;
        }
        return new String(prefix, StandardCharsets.US_ASCII).matches("HTTP/1\\.[01] [1-5][0-9]{2}[ \\r]")
                ? Result.REACHABLE : Result.UNKNOWN;
    }

    static Result classify(IOException error) {
        for (Throwable cause = error; cause != null; cause = cause.getCause()) {
            if (cause instanceof CertificateException || cause instanceof SSLPeerUnverifiedException)
                return Result.UNTRUSTED;
        }
        return error instanceof SocketTimeoutException || error instanceof UnknownHostException
                || error instanceof SocketException ? Result.UNREACHABLE : Result.UNKNOWN;
    }
}

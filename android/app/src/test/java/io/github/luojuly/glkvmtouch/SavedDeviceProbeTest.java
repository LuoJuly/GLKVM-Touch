package io.github.luojuly.glkvmtouch;

import org.junit.Test;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.net.SocketTimeoutException;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.security.cert.CertificateException;
import javax.net.ssl.SSLHandshakeException;
import javax.net.ssl.SSLPeerUnverifiedException;

import static io.github.luojuly.glkvmtouch.SavedDeviceProbe.Result.*;
import static org.junit.Assert.*;

public class SavedDeviceProbeTest {
    @Test public void sendsOnlyHeadToSavedOrigin() {
        byte[] data = SavedDeviceProbe.request(PageScope.local("KVM.local:8443"));
        assertEquals("HEAD / HTTP/1.1\r\nHost: kvm.local:8443\r\nConnection: close\r\n\r\n",
                new String(data, StandardCharsets.US_ASCII));
        assertThrows(IllegalArgumentException.class, () -> SavedDeviceProbe.request(PageScope.cloud()));
        assertThrows(IllegalArgumentException.class, () -> SavedDeviceProbe.request(PageScope.practice()));
    }

    @Test public void invalidOrCancelledChecksNeverConnect() {
        SavedDeviceProbe probe = new SavedDeviceProbe();
        assertEquals(UNKNOWN, probe.check("https://name:pass@kvm.local/"));
        assertEquals(UNKNOWN, probe.check("https://kvm.local/?token=secret"));
        probe.cancel();
        assertEquals(UNKNOWN, probe.check("kvm.local"));
    }

    @Test public void httpStatusOnlyShowsReachability() throws IOException {
        for (int status : new int[]{200, 302, 401, 403, 405, 503}) {
            String reply = "HTTP/1.1 " + status + " Response\r\nLocation: https://outside.example/\r\n\r\n";
            ByteArrayInputStream stream = new ByteArrayInputStream(reply.getBytes(StandardCharsets.US_ASCII));
            assertEquals(REACHABLE, SavedDeviceProbe.response(stream));
            assertEquals(reply.length() - 13, stream.available());
        }
        for (String reply : new String[]{"", "HTTP/1.1 2", "HTTP/1.1 2000", "not an HTTP response"}) {
            assertEquals(UNKNOWN, SavedDeviceProbe.response(
                    new ByteArrayInputStream(reply.getBytes(StandardCharsets.US_ASCII))));
        }
    }

    @Test public void trustErrorsAreDistinctFromUnreachable() {
        SSLHandshakeException failure = new SSLHandshakeException("handshake");
        assertEquals(UNKNOWN, SavedDeviceProbe.classify(failure));
        failure.initCause(new CertificateException());
        assertEquals(UNTRUSTED, SavedDeviceProbe.classify(failure));
        assertEquals(UNTRUSTED, SavedDeviceProbe.classify(new SSLPeerUnverifiedException("host")));
        assertEquals(UNREACHABLE, SavedDeviceProbe.classify(new SocketTimeoutException()));
        assertEquals(UNREACHABLE, SavedDeviceProbe.classify(new UnknownHostException()));
    }
}

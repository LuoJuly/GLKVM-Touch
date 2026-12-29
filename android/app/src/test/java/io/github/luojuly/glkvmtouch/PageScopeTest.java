package io.github.luojuly.glkvmtouch;

import org.junit.Test;

import static org.junit.Assert.*;

public class PageScopeTest {
    @Test public void routeCanChangeOnlyWithinTheApprovedSource() {
        PageScope local = PageScope.local("kvm.local:8443");
        assertTrue(local.sameSource("https://KVM.local:8443/login?next=/", "https://kvm.local:8443/#/remote"));
        assertFalse(local.sameSource(local.startUrl, "https://kvm.local/"));
        assertFalse(local.sameSource("https://else.local/", local.startUrl));
        PageScope cloud = PageScope.cloud();
        assertTrue(cloud.sameSource("https://glkvm.cn:443/#login", "https://glkvm.cn/devices/1"));
        assertFalse(cloud.sameSource("https://auth.glkvm.cn/", "https://glkvm.cn/devices/1"));
        assertFalse(cloud.sameSource("https://glkvm.cn/", "https://name@glkvm.cn/"));
        assertFalse(cloud.sameSource("https://outside.example/", "https://outside.example/"));
        assertFalse(cloud.sameSource(PageScope.CLOUD, null));
        assertFalse(PageScope.practice().sameSource(PageScope.PRACTICE, PageScope.PRACTICE + "#another"));
    }

    @Test public void restrictLocalToSelectedHostAndEffectivePort() {
        PageScope local = PageScope.local("  KVM.local:8443 ");
        assertNotNull(local);
        assertEquals("https://kvm.local:8443/", local.startUrl);
        assertTrue(local.allows("https://KVM.local:8443/login?next=/video#ready"));
        assertFalse(local.allows("https://kvm.local/"));
        assertFalse(local.allows("https://sub.kvm.local:8443/"));
        assertFalse(local.allows("https://glkvm.cn/"));
        assertFalse(local.allows("https://kvm.local:8443@outside.example/"));
        assertTrue(PageScope.local("https://10.1.2.3:443/").allows("https://10.1.2.3/video"));
        assertEquals("https://172.31.0.255", PageScope.local("172.31.0.255").source("https://172.31.0.255/?secret"));
    }

    @Test public void rejectAmbiguousOrPublicLocalEntries() {
        for (String bad : new String[]{"", "https://", "example.com", "127.0.0.1", "172.32.0.1", "10.0.0.01",
                "0x0a000001", "192.168.2.256", "kvm.local.", "kvm.local:0", "kvm.local:65536", "kvm.local:00443",
                "http://kvm.local", "admin:x@kvm.local", "kvm.local/#x", "kvm.local/a", "kvm.local?code=x",
                "kvm.local\\@other.local", "file:///android_asset/practice.html", "javascript:alert(1)"}) {
            assertNull(bad, PageScope.local(bad));
        }
    }

    @Test public void cloudRequiresHttpsApprovedSuffixAndNoCredentials() {
        PageScope cloud = PageScope.cloud();
        for (String host : new String[]{"glkvm.cn", "auth.gl-inet.cn", "a.b.astrowarp.cn:443"}) {
            assertTrue(cloud.allows("https://" + host + "/?next=hi"));
        }
        for (String bad : new String[]{"http://glkvm.cn/", "data:text/html,hi", "https://xglkvm.cn/",
                "https://glkvm.cn.outside.example/", "https://glkvm.cn:444/", "https://name@glkvm.cn/",
                "https://glkvm.cn%2f@outside.test", "https://glkvm.cn\\@example.org/", "https://glkvm.cn./",
                "intent://glkvm.cn/", "https://10.0.0.1/", PageScope.PRACTICE}) assertFalse(bad, cloud.allows(bad));
    }

    @Test public void offlinePracticeHasOneUrlAndNoFileAccess() {
        PageScope practice = PageScope.practice();
        assertTrue(practice.allows(PageScope.PRACTICE));
        assertFalse(practice.allows(PageScope.PRACTICE + "?next=https://glkvm.cn"));
        assertFalse(practice.allows("file:///android_asset/practice.html"));
        assertFalse(practice.allows(PageScope.CLOUD));
    }

    @Test public void adaptsOnlyReviewedHooks() {
        String source = "const local = location.protocol === 'file:' && location.pathname.endsWith('/practice.html');\n" +
                "const device = false /* allowLocal */; const hid = false /* allowHID */;\n" +
                "const receiver = window.webkit.messageHandlers.touchSurface;";
        String code = ConsoleAssets.adapt(source, true);
        assertTrue(code.contains("const local = true;"));
        assertTrue(code.contains("({postMessage:receive,surface:receive.surface})"));
        assertFalse(code.contains("window.webkit"));
        assertFalse(code.contains("false"));
        assertTrue(ConsoleAssets.adapt(source, false).contains("location.protocol"));
    }
}

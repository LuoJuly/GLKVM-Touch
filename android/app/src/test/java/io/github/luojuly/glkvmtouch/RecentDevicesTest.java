package io.github.luojuly.glkvmtouch;

import org.junit.Test;
import static org.junit.Assert.*;

public class RecentDevicesTest {
    @Test public void restoreFiltersBadAndDuplicateAddressesAndPreservesNames() {
        RecentDevices data = new RecentDevices();
        data.restore("KVM.local:443", "  工作室\n", false);
        data.restore("https://kvm.local/", "另一条", true);
        data.restore("https://u:secret@kvm.local", "", true);
        data.restore("https://kvm.local?password=test", "", true);
        data.restore("https://glkvm.cn", "", true);
        data.restore("kvm.local:8443", "", true);
        assertEquals(2, data.displayed().size());
        assertEquals("kvm.local:8443", data.displayed().get(0).title());
        assertEquals("工作室", data.chronological().get(0).alias);
        assertTrue(data.visit(PageScope.local("KVM.local")));
        assertEquals("工作室", data.displayed().get(1).title());
        assertFalse(data.visit(PageScope.cloud()));
        assertFalse(data.visit(PageScope.practice()));
        assertEquals(2, data.displayed().size());
    }

    @Test public void editingAndUnpinningRestoreChronologicalOrder() {
        RecentDevices data = new RecentDevices();
        PageScope a = PageScope.local("a.local"), b = PageScope.local("b.local");
        data.visit(a);
        data.visit(b);
        data.update(a.startUrl, "主机", true);
        assertEquals("主机", data.displayed().get(0).title());
        assertEquals(b.startUrl, data.chronological().get(0).url);
        data.update(a.startUrl, "改名", false);
        assertEquals(b.startUrl, data.displayed().get(0).url);
        data.visit(a);
        assertEquals("改名", data.displayed().get(0).title());
        data.remove(a.startUrl);
        data.update(a.startUrl, "已移除", true);
        assertEquals(1, data.displayed().size());
        assertFalse(data.displayed().get(0).pinned);
    }

    @Test public void limitOnlyEvictsOldestUnpinnedEntry() {
        RecentDevices data = new RecentDevices();
        for (int i = 0; i < 10; i++) data.restore("kvm" + i + ".local", "", true);
        PageScope fresh = PageScope.local("new.local");
        assertFalse(data.visit(fresh));
        assertEquals(10, data.displayed().size());
        data.update("https://kvm3.local/", "", false);
        data.update("https://kvm7.local/", "", false);
        assertTrue(data.visit(fresh));
        assertEquals(10, data.displayed().size());
        assertEquals(fresh.startUrl, data.chronological().get(0).url);
        assertEquals("kvm3.local", data.displayed().get(9).address());
        assertTrue(data.visit(PageScope.local("kvm9.local")));
        assertEquals("kvm9.local", data.displayed().get(0).address());
    }

    @Test public void aliasCannotHideOrInjectAdditionalOriginLines() {
        assertEquals("工作室", RecentDevices.cleanName(" \r\n工\u202E作室\u0000 "));
        String name = RecentDevices.cleanName("12345678901234567890123😀extra");
        assertEquals("12345678901234567890123😀", name);
    }
}

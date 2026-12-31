package io.github.luojuly.glkvmtouch;

import org.junit.Test;
import java.time.LocalDateTime;
import static org.junit.Assert.*;

public class NativeStreamTest {
    @Test public void diagnosticsKeepOnlyNewestEvents(){
        String log="";
        LocalDateTime start=LocalDateTime.of(2026,1,2,3,4);
        for(int i=0;i<305;i++)log=DiagnosticLog.append(log,DiagnosticLog.Event.DIRECT,start.plusSeconds(i));
        assertEquals(300,log.split("\n").length);
        assertTrue(log.startsWith("2026-01-02 03:04:05   原生 H.264 首帧"));
        assertTrue(log.endsWith("03:09:04   原生 H.264 首帧\n"));
    }
    @Test public void baselineSpsAndThreeByteIdr(){
        AnnexB p=new AnnexB();
        p.read(new byte[]{1,0,0,0,0,1,0x67,66,0,31,(byte)0xf4,2,(byte)0x80,45,(byte)0xc8,0,0,1,0x65,1});
        assertEquals(1280,p.width);
        assertEquals(720,p.height);
        assertTrue(p.key);
        p.read(new byte[]{1,0,0,0,1,0x41,1});
        assertFalse(p.key);
        assertEquals(1280,p.width);
    }
    @Test(expected=IllegalArgumentException.class) public void rejectsTruncatedHeader(){
        new AnnexB().read(new byte[]{1,1,0,0,1,0x67,66,0});
    }
    @Test(expected=IllegalArgumentException.class) public void rejectsUnboundedCodes(){
        byte[] data=new byte[4096];data[4]=1;data[5]=0x67;data[6]=66;
        new AnnexB().read(data);
    }
}

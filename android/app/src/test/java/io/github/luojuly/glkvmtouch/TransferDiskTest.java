package io.github.luojuly.glkvmtouch;

import static org.junit.Assert.*;
import org.junit.Test;
import java.io.*;
import java.nio.*;
import java.util.*;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;
import static io.github.luojuly.glkvmtouch.DeviceClient.Failure;

public class TransferDiskTest {
    @Test public void usbRoundTripAndCorruptChains()throws Exception{
        int serial=TransferDisk.serial("Touch-FFEEDDCC-0000-4000-8999-000000000000.img");
        String name="有中文的长文件名 带空格和符号.png";
        byte[] input=new byte[2099];new Random(1).nextBytes(input);
        byte[] bytes=TransferDisk.usb(serial,name,input);
        assertArrayEquals(input,TransferDisk.read(bytes,serial).get(name));
        assertThrows(Failure.class,()->TransferDisk.read(bytes,123));
        bytes[516]=2;
        assertThrows(Failure.class,()->TransferDisk.read(bytes,serial));
        bytes[516+32768]=2;
        assertThrows(Failure.class,()->TransferDisk.read(bytes,serial));
        assertTrue(TransferDisk.read(TransferDisk.usb(serial,null,null),serial).isEmpty());
    }
    @Test public void rejectsUnsafeNamesAndUnboundedStreams(){
        for(String name:List.of("nul.txt","con","x/y","x\\y","a\nb",".hidden","..","A:","A?","a."))
            assertFalse(name,TransferDisk.valid(name));
        assertFalse(MediaDrive.valid("folder/../bad"));
        assertFalse(MediaDrive.valid("/bad"));
        assertTrue(MediaDrive.valid("folder/a.iso"));
        for(int size:new int[]{3,5})assertThrows(Failure.class,()->MediaDrive.copy(new ByteArrayInputStream(new byte[4]),
                new ByteArrayOutputStream(),size,n->{}));
    }
    @Test public void isoHasMinimumTrackTwoEndianSizesAndOriginalData()throws Exception{
        byte[] data="你好".getBytes(StandardCharsets.UTF_8);
        byte[] iso=TransferDisk.iso("TEXT.TXT",data);
        assertEquals(300*2048,iso.length);
        assertEquals("CD001",new String(iso,32769,5,StandardCharsets.US_ASCII));
        var b=ByteBuffer.wrap(iso);
        assertEquals(300,b.getInt(32768+84));
        assertEquals(300,b.order(ByteOrder.LITTLE_ENDIAN).getInt(32768+80));
        assertArrayEquals(data,Arrays.copyOfRange(iso,21*2048,21*2048+data.length));
        assertThrows(Failure.class,()->TransferDisk.iso("BAD.EXE",data));
    }
    @Test public void busyOrIncompleteMediaIsNeverAssumedUsable()throws Exception{
        JSONObject root=new JSONObject("{\"enabled\":true,\"online\":true,\"busy\":true,\"drive\":{\"connected\":false},"+
                "\"storage\":{\"images\":{\"demo.iso\":{\"size\":20,\"complete\":false}}}}");
        var disk=new MediaDrive(root);
        assertFalse(disk.idle);
        assertThrows(Failure.class,()->disk.length("demo.iso"));
        root.put("busy",false);assertTrue(new MediaDrive(root).idle);
        root.put("online",false);assertThrows(Failure.class,()->new MediaDrive(root));
    }
}

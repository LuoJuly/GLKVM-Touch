package io.github.luojuly.glkvmtouch;

import static org.junit.Assert.*;
import org.json.JSONObject;
import org.junit.Test;

public class BitratePolicyTest {
    private static DeviceSettings.Stream stream(int rate,int fps)throws Exception{
        return new DeviceSettings.Stream(new JSONObject("{\"features\":{\"h264\":true},"+
                "\"limits\":{\"h264_bitrate\":{\"min\":500,\"max\":8000},\"desired_fps\":{\"min\":1,\"max\":60}},"+
                "\"params\":{\"h264_bitrate\":"+rate+",\"desired_fps\":"+fps+"}}"));
    }
    @Test public void adaptationHasCooldownAndNeverExceedsInitial()throws Exception{
        BitratePolicy policy=new BitratePolicy(stream(4000,30));
        assertEquals(1000,policy.minimum);
        assertEquals(0,policy.target(100,210,-1,0));
        assertEquals(0,policy.target(100,-1,3,1000));
        assertEquals(3000,policy.target(100,220,-1,2000));
        policy.confirm(3000,2000);
        for(int i=3;i<17;i++)assertEquals(0,policy.target(100,55,1,i*1000));
        assertEquals(3500,policy.target(100,55,1,17000));
        assertFalse(policy.matches(stream(4500,30),4500));
        assertTrue(policy.unchanged(stream(3000,30)));
        assertFalse(policy.unchanged(stream(3000,60)));
        assertFalse(policy.unchanged(stream(2800,30)));
    }
    @Test public void missingDataPausesAndBreaksStreaks()throws Exception{
        BitratePolicy policy=new BitratePolicy(stream(2000,30));
        for(int i=0;i<8;i++)assertEquals(0,policy.target(0,250,4,i*1000));
        for(int i=8;i<16;i++)assertEquals(0,policy.target(500,-1,-1,i*1000));
        assertEquals(0,policy.target(500,250,4,16000));
        assertEquals(0,policy.target(500,250,4,17000));
        assertEquals(0,policy.target(500,250,4,20000));
        assertThrows(DeviceClient.Failure.class,()->new BitratePolicy(stream(500,30)));
    }
}

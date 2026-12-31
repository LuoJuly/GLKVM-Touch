package io.github.luojuly.glkvmtouch;

import java.util.HashMap;
import java.util.Map;

/** Mirror SessionBitratePolicy. A quiet desktop is not evidence of network congestion. */
final class BitratePolicy {
    final int initial, minimum;
    private int current, bad, good;
    private long lastSample=-1, lastWrite=-1;
    private final DeviceSettings.Stream baseline;

    BitratePolicy(DeviceSettings.Stream state) throws DeviceClient.Failure {
        baseline=state;
        String rate=state.current.get("h264_bitrate");
        current=initial=rate==null?0:Integer.parseInt(rate);
        if(state.bitrate==null || initial<=Math.max(1,state.bitrate.min) || initial>state.bitrate.max)
            throw new DeviceClient.Failure("没有可调的 H.264 码率范围。");
        minimum=Math.max(state.bitrate.min,1+(initial-1)/4);
    }

    int target(int kbps, int rtt, double loss, long now) {
        if(now<=lastSample || now-lastSample>2500) bad=good=0;
        lastSample=now;
        if(kbps<=0 || rtt < -1 || !Double.isFinite(loss) || (loss<0 && loss!=-1) || loss>100) {
            bad=good=0;
            return 0;
        }
        bad=loss>=3 || rtt>=200 ? Math.min(3,bad+1) : 0;
        good=rtt>=0 && rtt<=100 && loss<=1 ? Math.min(10,good+1) : 0;
        if(lastWrite>=0 && now-lastWrite<15000) return 0;
        if(bad==3 && current>minimum) return Math.max(minimum,current-Math.max(1,current/4));
        if(good==10 && current<initial) return current+Math.min(initial-current,Math.max(1,initial/8));
        return 0;
    }

    private static boolean same(DeviceSettings.Range a,DeviceSettings.Range b){
        return a==b || a!=null && b!=null && a.min==b.min && a.max==b.max;
    }
    boolean matches(DeviceSettings.Stream state,int rate){
        Map<String,String> expected=new HashMap<>(baseline.current);
        expected.put("h264_bitrate",Integer.toString(rate));
        return rate>=minimum && rate<=initial && state.current.equals(expected)
                && same(state.bitrate,baseline.bitrate) && same(state.fps,baseline.fps)
                && state.resolutions.equals(baseline.resolutions);
    }
    boolean unchanged(DeviceSettings.Stream state){return matches(state,current);}
    void confirm(int rate,long now){
        current=rate;
        lastWrite=now;
        bad=good=0;
    }
}

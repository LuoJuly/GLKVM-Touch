package io.github.luojuly.glkvmtouch;

import android.content.Context;
import org.json.*;
import org.webrtc.*;
import java.util.*;
import java.util.function.Consumer;

/** Janus messages use the existing authenticated tunnel. SDP, ICE and media stay in libwebrtc. */
final class AndroidPeer implements PeerConnection.Observer {
    private final Consumer<String> send;
    private final Consumer<Runnable> dispatch;
    private final VideoSink sink;
    private final boolean sound;
    private final List<IceCandidate> queued=new ArrayList<>();
    private boolean remote;
    private PeerConnectionFactory factory;
    private PeerConnection pc;
    private AudioSource audio;
    private AudioTrack microphone;
    private VideoSource video;
    private VideoTrack local;
    private CameraVideoCapturer camera;
    private SurfaceTextureHelper helper;

    AndroidPeer(Consumer<String> send,Consumer<Runnable> dispatch,VideoSink sink,boolean sound){
        this.send=send;this.dispatch=dispatch;this.sink=sink;this.sound=sound;
    }
    void open(Context context,EglBase.Context egl,JSONArray servers,boolean mic,boolean cam){
        List<PeerConnection.IceServer> ice=new ArrayList<>();
        for(int i=0;servers!=null&&i<servers.length()&&i<32;i++){
            JSONObject server=servers.optJSONObject(i);
            JSONArray urls=server==null?null:server.optJSONArray("urls");
            for(int j=0;urls!=null&&j<urls.length()&&j<16;j++){
                String url=urls.optString(j);
                if(url.matches("(?i)(stun|turn|turns):.+"))
                    ice.add(PeerConnection.IceServer.builder(url).setUsername(server.optString("username"))
                            .setPassword(server.optString("credential")).createIceServer());
            }
        }
        factory=PeerConnectionFactory.builder().setVideoDecoderFactory(new DefaultVideoDecoderFactory(egl))
                .setVideoEncoderFactory(new DefaultVideoEncoderFactory(egl,true,true)).createPeerConnectionFactory();
        PeerConnection.RTCConfiguration config=new PeerConnection.RTCConfiguration(ice);
        config.sdpSemantics=PeerConnection.SdpSemantics.UNIFIED_PLAN;
        pc=Objects.requireNonNull(factory.createPeerConnection(config,this));
        if(mic){
            audio=factory.createAudioSource(new MediaConstraints());
            microphone=factory.createAudioTrack("mic",audio);
            pc.addTrack(microphone,Collections.singletonList("local"));
        }
        if(cam){
            CameraEnumerator cameras=Camera2Enumerator.isSupported(context)?new Camera2Enumerator(context):new Camera1Enumerator(true);
            for(String name:cameras.getDeviceNames()){
                if(cameras.isFrontFacing(name)){camera=cameras.createCapturer(name,null);break;}
            }
            if(camera==null)camera=cameras.createCapturer(cameras.getDeviceNames()[0],null);
            helper=SurfaceTextureHelper.create("GLKVM camera",egl);
            video=factory.createVideoSource(false);
            camera.initialize(helper,context,video.getCapturerObserver());
            camera.startCapture(640,480,24);
            local=factory.createVideoTrack("camera",video);
            pc.addTrack(local,Collections.singletonList("local"));
        }
    }
    private class Observer implements SdpObserver {
        public void onCreateSuccess(SessionDescription description){}
        public void onSetSuccess(){}
        public void onCreateFailure(String error){fail();}
        public void onSetFailure(String error){fail();}
    }
    void offer(String sdp){
        remote=false;
        pc.setRemoteDescription(new Observer(){
            @Override public void onSetSuccess(){dispatch.accept(()->{
                remote=true;
                for(IceCandidate c:queued)pc.addIceCandidate(c);
                queued.clear();
                pc.createAnswer(new Observer(){
                    @Override public void onCreateSuccess(SessionDescription answer){
                        dispatch.accept(()->pc.setLocalDescription(new Observer(){
                            @Override public void onSetSuccess(){
                                send.accept("\"answer\":"+JSONObject.quote(answer.description));
                            }
                        },answer));
                    }
                },new MediaConstraints());
            });}
        },new SessionDescription(SessionDescription.Type.OFFER,sdp));
    }
    void ice(JSONObject m){
        IceCandidate candidate=new IceCandidate(m.optString("sdpMid"),m.optInt("sdpMLineIndex"),m.optString("candidate"));
        if(remote)pc.addIceCandidate(candidate);
        else if(queued.size()<128)queued.add(candidate);
    }
    void stats(){
        pc.getStats(report->{
            Map<String,RTCStats> stats=report.getStatsMap();
            JSONObject out=new JSONObject();
            try{
                for(RTCStats stat:stats.values()){
                    Map<String,Object> v=stat.getMembers();
                    if("inbound-rtp".equals(stat.getType())&&"video".equals(v.get("kind"))){
                        for(String key:new String[]{"bytesReceived","packetsLost","packetsReceived"})out.put(key,v.get(key));
                        RTCStats codec=stats.get(v.get("codecId"));
                        if(codec!=null)out.put("mimeType",codec.getMembers().get("mimeType"));
                    }
                    if("candidate-pair".equals(stat.getType())&&Boolean.TRUE.equals(v.get("nominated"))
                            &&"succeeded".equals(v.get("state")))out.put("rtt",v.get("currentRoundTripTime"));
                }
                send.accept("\"stats\":"+out);
            }catch(JSONException ignored){}
        });
    }
    private void fail(){send.accept("\"failure\":true");}
    @Override public void onIceCandidate(IceCandidate c){
        send.accept("\"candidate\":{\"candidate\":"+JSONObject.quote(c.sdp)+",\"sdpMid\":"+JSONObject.quote(c.sdpMid)+
                ",\"sdpMLineIndex\":"+c.sdpMLineIndex+"}");
    }
    @Override public void onIceGatheringChange(PeerConnection.IceGatheringState state){
        if(state==PeerConnection.IceGatheringState.COMPLETE)send.accept("\"candidate\":{\"completed\":true}");
    }
    @Override public void onIceConnectionChange(PeerConnection.IceConnectionState state){
        if(state==PeerConnection.IceConnectionState.FAILED)fail();
    }
    @Override public void onAddTrack(RtpReceiver receiver,MediaStream[] streams){
        MediaStreamTrack track=receiver.track();
        if(track instanceof VideoTrack)((VideoTrack)track).addSink(sink);
        if(track instanceof AudioTrack)track.setEnabled(sound);
    }
    @Override public void onSignalingChange(PeerConnection.SignalingState state){}
    @Override public void onIceConnectionReceivingChange(boolean active){}
    @Override public void onIceCandidatesRemoved(IceCandidate[] candidates){}
    @Override public void onAddStream(MediaStream stream){}
    @Override public void onRemoveStream(MediaStream stream){}
    @Override public void onDataChannel(DataChannel channel){channel.close();}
    @Override public void onRenegotiationNeeded(){}
    void close(){
        if(camera!=null){
            try{camera.stopCapture();}catch(InterruptedException e){Thread.currentThread().interrupt();}
            camera.dispose();
        }
        if(pc!=null)pc.dispose();
        if(local!=null)local.dispose();
        if(video!=null)video.dispose();
        if(helper!=null)helper.dispose();
        if(microphone!=null)microphone.dispose();
        if(audio!=null)audio.dispose();
        if(factory!=null)factory.dispose();
    }
}

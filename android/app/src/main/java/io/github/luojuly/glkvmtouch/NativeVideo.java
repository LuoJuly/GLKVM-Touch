package io.github.luojuly.glkvmtouch;

import android.graphics.SurfaceTexture;
import android.os.Build;
import android.os.SystemClock;
import android.view.*;
import android.widget.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.function.Consumer;
import org.json.JSONObject;
import org.webrtc.*;
import okio.ByteString;

/** Texture below the transparent local controls. Only geometry and counters cross the WebView port. */
final class NativeVideo implements TextureView.SurfaceTextureListener {
    private static boolean initialized;
    private final MainActivity host;
    private final TextureView view;
    private final Consumer<String> send;
    private final DesktopRecording recording;
    private final ExecutorService codec=Executors.newSingleThreadExecutor();
    private final EglBase egl;
    private final EglRenderer display=new EglRenderer("GLKVM");
    private volatile Session current;
    private boolean closed;
    private Magnifier glass;
    private ImageView legacyGlass;
    private long lastCopy;
    private final Runnable dismiss=()->{
        if(Build.VERSION.SDK_INT>=28&&glass!=null)glass.dismiss();
        if(legacyGlass!=null)legacyGlass.setVisibility(View.INVISIBLE);
    };

    NativeVideo(MainActivity host,FrameLayout stack,Consumer<String> send,DesktopRecording recording){
        this.host=host;this.send=send;this.recording=recording;
        if(!initialized){
            PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(host.getApplicationContext())
                    .createInitializationOptions());
            initialized=true;
        }
        egl=EglBase.create();
        display.init(egl.getEglBaseContext(),EglBase.CONFIG_PLAIN,new GlRectDrawer());
        view=new TextureView(host);
        view.setAlpha(0);
        view.setSurfaceTextureListener(this);
        stack.addView(view,-1,-1);
    }
    @Override public void onSurfaceTextureAvailable(SurfaceTexture surface,int w,int h){display.createEglSurface(surface);}
    @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture surface){
        if(closed)return true;
        display.releaseEglSurface(surface::release);
        return false;
    }
    @Override public void onSurfaceTextureSizeChanged(SurfaceTexture surface,int w,int h){}
    @Override public void onSurfaceTextureUpdated(SurfaceTexture surface){}

    private final class Session implements VideoSink {
        final int id;
        final boolean rtc;
        final AtomicInteger bytes=new AtomicInteger();
        final AtomicBoolean failed=new AtomicBoolean();
        final Semaphore slots=new Semaphore(6);
        DirectDecoder decoder;
        AndroidPeer peer;
        volatile int width,height;
        int frames;
        long last;
        Session(int id,boolean rtc){this.id=id;this.rtc=rtc;}
        void emit(String fields){
            view.post(()->{if(current==this)send.accept("{\"nativeId\":"+id+","+fields+"}");});
        }
        void fail(){if(failed.compareAndSet(false,true))emit("\"failure\":true");}
        void run(Runnable action){
            try{
                codec.execute(()->{
                    if(current!=this||failed.get())return;
                    try{action.run();}catch(RuntimeException|LinkageError unavailable){fail();}
                });
            }catch(RejectedExecutionException disposed){/* activity closed */}
        }
        @Override public synchronized void onFrame(VideoFrame frame){
            if(current!=this||failed.get())return;
            display.onFrame(frame);
            recording.frame(frame);
            frames++;
            long now=SystemClock.elapsedRealtime();
            int w=frame.getRotatedWidth(),h=frame.getRotatedHeight();
            if(width==w&&height==h&&now-last<250)return;
            if(width==0)view.post(()->{if(current==this)host.log.record(rtc?DiagnosticLog.Event.RTC:DiagnosticLog.Event.DIRECT);});
            width=w;height=h;last=now;
            emit("\"frames\":"+frames+",\"width\":"+w+",\"height\":"+h+",\"bytes\":"+bytes.getAndSet(0));
            frames=0;
        }
    }

    boolean accept(int id,ByteString packet){
        Session s=current;
        if(s==null||s.id!=id||s.rtc||packet.getByte(0)!=1)return false;
        try{
            if(!s.slots.tryAcquire(250,TimeUnit.MILLISECONDS)){s.fail();return true;}
        }catch(InterruptedException e){Thread.currentThread().interrupt();s.fail();return true;}
        s.run(()->{
            try{s.bytes.addAndGet(packet.size()-2);s.decoder.decode(packet.toByteArray());}
            finally{s.slots.release();}
        });
        return true;
    }

    void command(JSONObject m,boolean sound,boolean mic,boolean camera){
        int id=m.optInt("nativeId");
        if(id<=0||closed)return;
        if(m.has("openVideo")){
            stop();
            Session s=current=new Session(id,m.optBoolean("rtc"));
            s.run(()->{
                if(s.rtc){
                    s.peer=new AndroidPeer(s::emit,s::run,s,sound);
                    s.peer.open(host.getApplicationContext(),egl.getEglBaseContext(),m.optJSONArray("servers"),mic,camera);
                }else s.decoder=new DirectDecoder(egl.getEglBaseContext(),s);
            });
            return;
        }
        Session s=current;
        if(s==null||s.id!=id)return;
        if(m.has("closeVideo")){stop();return;}
        if(m.has("offer"))s.run(()->s.peer.offer(m.optString("offer")));
        if(m.has("candidate"))s.run(()->s.peer.ice(m.optJSONObject("candidate")));
        if(m.has("stats"))s.run(()->s.peer.stats());
        if(m.has("position")){
            int w=view.getWidth(),h=view.getHeight(),turns=m.optInt("turns")&3;
            if(w<=0||h<=0)return;
            float x=(float)m.optDouble("x")*w,y=(float)m.optDouble("y")*h;
            float width=(float)m.optDouble("w")*w,height=(float)m.optDouble("h")*h;
            if(!(width>0&&height>0&&width<100000&&height<100000&&Float.isFinite(x+y)))return;
            view.setRotation(90*turns);
            view.setScaleX((turns%2==0?width:height)/w);
            view.setScaleY((turns%2==0?height:width)/h);
            view.setTranslationX(x+(width-w)/2);view.setTranslationY(y+(height-h)/2);
            view.setAlpha(1);
        }
        if(m.has("loupe")){
            FrameLayout parent=(FrameLayout)view.getParent();
            if(parent==null)return;
            float x=(float)m.optDouble("x")*parent.getWidth(),y=(float)m.optDouble("y")*parent.getHeight();
            if(Build.VERSION.SDK_INT>=28){
                if(glass==null)glass=new Magnifier(parent);
                glass.show(x,y);
            }else legacyLoupe(parent,x,y);
            view.removeCallbacks(dismiss);view.postDelayed(dismiss,950);
        }
    }
    // Android 8 lacks Magnifier. Copy a small region of the composed window at most 15 times/s.
    private void legacyLoupe(FrameLayout parent,float x,float y){
        long now=SystemClock.elapsedRealtime();
        int size=host.dp(106),side=size/2;
        if(now-lastCopy<66||parent.getWidth()<size||parent.getHeight()<size)return;
        lastCopy=now;
        if(legacyGlass==null){
            legacyGlass=new ImageView(host);
            legacyGlass.setScaleType(ImageView.ScaleType.FIT_XY);
            legacyGlass.setBackgroundColor(0xffffffff);
            legacyGlass.setPadding(2,2,2,2);
            parent.addView(legacyGlass,size,size);
        }
        int[] location=new int[2];parent.getLocationInWindow(location);
        int left=location[0]+Math.max(0,Math.min((int)x-side/2,parent.getWidth()-side));
        int top=location[1]+Math.max(0,Math.min((int)y-side/2,parent.getHeight()-side));
        android.graphics.Bitmap bitmap=android.graphics.Bitmap.createBitmap(side,side,android.graphics.Bitmap.Config.ARGB_8888);
        Session session=current;
        PixelCopy.request(host.getWindow(),new android.graphics.Rect(left,top,left+side,top+side),bitmap,result->{
            if(result!=PixelCopy.SUCCESS||current!=session||lastCopy!=now||SystemClock.elapsedRealtime()-now>900)return;
            legacyGlass.setImageBitmap(bitmap);
            legacyGlass.setX(Math.max(0,Math.min(parent.getWidth()-size,x-side)));
            legacyGlass.setY(y>size+side?y-size-side:y+side);
            legacyGlass.setVisibility(View.VISIBLE);
        },view.getHandler());
    }
    boolean snapshot(Consumer<android.graphics.Bitmap> accept){
        Session s=current;
        if(s==null)return false;
        display.addFrameListener(bitmap->view.post(()->{if(current==s&&bitmap!=null)accept.accept(bitmap);}),1);
        return true;
    }
    boolean record(){
        Session s=current;
        if(s==null)return false;
        recording.startNative(egl.getEglBaseContext(),s.width,s.height);
        return true;
    }
    void stop(){
        Session s=current;
        if(s==null)return;
        current=null;
        view.removeCallbacks(dismiss);dismiss.run();
        view.setAlpha(0);
        recording.stopNative();
        codec.execute(()->{
            try{
                if(s.peer!=null)s.peer.close();
                if(s.decoder!=null)s.decoder.close();
            }catch(RuntimeException ignored){}
        });
    }
    void close(){
        stop();closed=true;
        view.setSurfaceTextureListener(null);
        display.release();
        codec.execute(egl::release);
        codec.shutdown();
    }
}

package io.github.luojuly.glkvmtouch;

import android.app.AlertDialog;
import android.media.MediaRecorder;
import org.webrtc.*;
import android.net.Uri;
import java.io.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.Consumer;

/** Encode just the remote canvas; keep short-lived output private until the user chooses a destination. */
final class DesktopRecording {
    private final MainActivity host;
    private final Consumer<String> feedback;
    private final ExecutorService io=Executors.newSingleThreadExecutor();
    private File file;
    private OutputStream stream;
    private boolean failed;
    private volatile boolean closed;
    boolean active;
    private boolean saving;
    private boolean foreground=true;
    private boolean pendingExport;
    private MediaRecorder recorder;
    private volatile EglRenderer encoder;
    DesktopRecording(MainActivity host,Consumer<String> feedback){
        this.host=host;this.feedback=feedback;
        io.execute(()->{
            File[] old=host.getCacheDir().listFiles((dir,name)->name.matches("remote-[0-9]+[.](mp4|webm)"));
            if(old!=null)for(File f:old)if(f.lastModified()<System.currentTimeMillis()-86400000L)f.delete();
        });
    }
    boolean canExit(DesktopTunnel tunnel){
        if(active){
            new AlertDialog.Builder(host).setTitle("正在录制远程画面")
                    .setMessage("请先停止录制并选择导出或丢弃，再退出桌面。")
                    .setNegativeButton("继续录制",null)
                    .setPositiveButton("停止录制",(d,i)->{if(active&&!closed)toggle(tunnel);}).show();
        }else if(saving)feedback.accept("请先完成录屏导出");
        return !active&&!saving;
    }
    void foreground(boolean visible){
        foreground=visible;
        if(visible&&pendingExport&&!closed)offerExport();
    }
    void toggle(DesktopTunnel tunnel){toggle(tunnel,null);}
    void toggle(DesktopTunnel tunnel,NativeVideo video){
        if(saving){feedback.accept("请先处理上一段录屏");return;}
        if(active){if(!stopNative())tunnel.send("{\"endRecord\":true}");return;}
        active=true;
        host.log.record(DiagnosticLog.Event.RECORD);
        if(video!=null&&video.record())return;
        tunnel.send("{\"record\":true}");
    }
    void startNative(EglBase.Context context,int width,int height){
        if(width<=0||height<=0){event("error");return;}
        failed=false;
        try{
            file=File.createTempFile("remote-",".mp4",host.getCacheDir());
            MediaRecorder r=recorder=new MediaRecorder();
            r.setVideoSource(MediaRecorder.VideoSource.SURFACE);
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4);
            r.setVideoEncoder(MediaRecorder.VideoEncoder.H264);
            double scale=Math.min(1,Math.min(1920.0/Math.max(width,height),1080.0/Math.min(width,height)));
            r.setVideoSize((int)(width*scale)&~1,(int)(height*scale)&~1);
            r.setVideoFrameRate(30);
            r.setVideoEncodingBitRate(6000000);
            r.setOutputFile(file.getAbsolutePath());
            r.setOnErrorListener((source,what,extra)->{if(source==recorder){failed=true;stopNative();}});
            r.prepare();
            encoder=new EglRenderer("GLKVM recording");
            encoder.init(context,EglBase.CONFIG_RECORDABLE,new GlRectDrawer(),true);
            encoder.createEglSurface(r.getSurface());
            encoder.setFpsReduction(30);
            r.start();
            feedback.accept("正在录制桌面，点工具停止");
        }catch(IOException|RuntimeException e){
            failed=true;
            if(!stopNative())event("error");
        }
    }
    void frame(VideoFrame frame){
        EglRenderer sink=encoder;
        if(sink!=null)sink.onFrame(frame);
    }
    boolean stopNative(){
        if(recorder==null)return false;
        MediaRecorder r=recorder;recorder=null;
        EglRenderer sink=encoder;encoder=null;
        try{
            if(sink!=null)sink.release();
            r.stop();
        }catch(RuntimeException e){failed=true;}
        finally{r.release();}
        event(failed?"error":"done");
        return true;
    }
    void event(String state){
        if(!active||closed)return;
        if("mp4".equals(state)||"webm".equals(state)){
            io.execute(()->{
                failed=false;
                try{
                    file=File.createTempFile("remote-","."+state,host.getCacheDir());
                    stream=new BufferedOutputStream(new FileOutputStream(file));
                }catch(IOException e){failed=true;}
            });
            feedback.accept("正在录制桌面，点工具停止");
            return;
        }
        active=false;saving=true;
        io.execute(()->{
            finishStream();
            boolean ok="done".equals(state)&&!failed&&file!=null&&file.length()>0;
            host.runOnUiThread(()->{
                if(closed)return;
                if(!ok){discard();feedback.accept("录屏失败，请检查 WebView、编码支持和剩余空间");return;}
                offerExport();
            });
        });
    }
    private void offerExport(){
        pendingExport=!foreground;
        if(pendingExport||closed||host.isFinishing())return;
        new AlertDialog.Builder(host).setTitle("录屏已结束").setMessage("只录制远程画面，不含声音或操作按钮。")
                .setCancelable(false).setNegativeButton("丢弃",(d,i)->discard())
                .setPositiveButton("导出",(d,i)->{
                    String ext=file.getName().endsWith(".mp4")?"mp4":"webm";
                    host.exportRecording("GLKVM-"+System.currentTimeMillis()+"."+ext,"video/"+ext,this::export);
                }).show();
    }
    void write(byte[] chunk){
        if(active&&!closed)io.execute(()->{
            if(stream==null||failed)return;
            try{stream.write(chunk,1,chunk.length-1);}catch(IOException e){failed=true;}
        });
    }
    private void finishStream(){
        if(stream!=null)try{stream.close();}catch(IOException e){failed=true;}
        stream=null;
    }
    private void discard(){
        if(closed)return;
        io.execute(this::clean);
        saving=false;
    }
    private void clean(){
        finishStream();
        if(file!=null)file.delete();
        file=null;
    }
    private void export(Uri uri){
        if(closed)return;
        if(uri==null){offerExport();return;}
        io.execute(()->{
            boolean ok=false;
            try(var in=new FileInputStream(file);var out=host.getContentResolver().openOutputStream(uri,"wt")){
                if(out!=null){MediaDrive.copy(in,out,file.length(),n->{});ok=true;}
            }catch(IOException|RuntimeException e){ok=false;}
            if(ok)clean();
            boolean saved=ok;
            String message=ok?"录屏已导出":"无法写入录屏";
            host.runOnUiThread(()->{
                if(closed)return;
                saving=!saved;
                feedback.accept(message);
                if(!saved)offerExport();
            });
        });
    }
    void close(){
        closed=true;
        stopNative();
        io.execute(this::clean);
        io.shutdown();
    }
}

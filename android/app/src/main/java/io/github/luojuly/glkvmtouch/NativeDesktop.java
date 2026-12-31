package io.github.luojuly.glkvmtouch;

import android.app.AlertDialog;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.view.Gravity;
import android.view.View;
import android.webkit.*;
import android.widget.*;
import androidx.webkit.*;
import org.json.JSONObject;
import java.io.ByteArrayInputStream;
import java.util.ArrayDeque;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import static android.view.ViewGroup.LayoutParams.*;

/** A separate, asset-only document for the decoder and touch UI. No device web content is loaded. */
final class NativeDesktop {
    private static final String ORIGIN="https://desktop.invalid";
    private static final String DOCUMENT="<!doctype html><meta name=viewport content='width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no'>"+
            "<meta http-equiv='Content-Security-Policy' content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; media-src blob:; base-uri 'none'; form-action 'none'\">"+
            "<style>html,body{margin:0;height:100%;background:black;overflow:hidden}body{display:grid;place-items:center}canvas{position:absolute;inset:0;margin:auto}</style>"+
            "<canvas id=desktop class=stream hidden></canvas>";
    final LinearLayout container;
    private final MainActivity host;
    final PageScope scope;
    final DeviceClient client;
    private final WebView web;
    private final DesktopCapture capture;
    private final TextView status;
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final ArrayDeque<String> history=new ArrayDeque<>();
    private DesktopTunnel tunnel;
    private boolean ready,paused,closed,requesting,relative,dead;
    private boolean sound,mic,camera;
    private int mode;
    private String last="等待首帧";

    static boolean supported(){
        return WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_ARRAY_BUFFER)
                &&WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_PORT_SET_MESSAGE_CALLBACK)
                &&WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_PORT_POST_MESSAGE)
                &&WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_PORT_CLOSE)
                &&WebViewFeature.isFeatureSupported(WebViewFeature.CREATE_WEB_MESSAGE_CHANNEL)
                &&WebViewFeature.isFeatureSupported(WebViewFeature.POST_WEB_MESSAGE);
    }

    @android.annotation.SuppressLint("SetJavaScriptEnabled")
    NativeDesktop(MainActivity host,PageScope scope,DeviceClient client,ConsoleAssets assets,String script) {
        this.host=host;this.scope=scope;this.client=client;
        container=new LinearLayout(host);
        container.setOrientation(LinearLayout.VERTICAL);
        capture=new DesktopCapture(host,assets.frame);
        LinearLayout bar=new LinearLayout(host);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setBackgroundColor(host.card);
        bar.addView(host.button("设备",host.ink,host.card,()->host.manage(scope)));
        status=host.label("准备连接…",12,host.ink,true);
        status.setGravity(Gravity.CENTER);
        status.setMaxLines(2);
        status.setOnClickListener(v->options());
        bar.addView(status,new LinearLayout.LayoutParams(0,WRAP_CONTENT,1));
        bar.addView(host.button("截图",host.ink,host.card,this::snapshot));
        bar.addView(host.button("工具",host.ink,host.card,this::options));
        bar.addView(host.button("退出",host.tint,host.card,host::exitSession));
        container.addView(bar,MATCH_PARENT,WRAP_CONTENT);
        web=new WebView(host);
        web.setBackgroundColor(0xff000000);
        web.setKeepScreenOn(true);
        container.addView(web,new LinearLayout.LayoutParams(MATCH_PARENT,0,1));
        WebSettings settings=web.getSettings();
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setBlockNetworkLoads(true);
        settings.setJavaScriptEnabled(true);
        settings.setMediaPlaybackRequiresUserGesture(false);
        web.setWebChromeClient(new WebChromeClient(){
            @Override public void onPermissionRequest(PermissionRequest req){
                if(!closed&&!paused&&ORIGIN.equals(req.getOrigin().toString().replaceFirst("/$",""))){
                    for(String r:req.getResources()){
                        if(mic&&r.equals(PermissionRequest.RESOURCE_AUDIO_CAPTURE))continue;
                        if(camera&&r.equals(PermissionRequest.RESOURCE_VIDEO_CAPTURE))continue;
                        req.deny();return;
                    }
                    req.grant(req.getResources());
                }else req.deny();
            }
        });
        web.setWebViewClient(new WebViewClient(){
            @Override public boolean shouldOverrideUrlLoading(WebView v,WebResourceRequest r){return true;}
            @Override public WebResourceResponse shouldInterceptRequest(WebView v,WebResourceRequest r){
                return new WebResourceResponse("text/plain","UTF-8",new ByteArrayInputStream(new byte[0]));
            }
            @Override public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail detail){
                dead=true;
                if(!closed)host.exitSession();
                return true;
            }
            @android.annotation.SuppressLint("RequiresFeature") // All channel capabilities checked together in supported().
            @Override public void onPageFinished(WebView view,String url){
                if(closed||tunnel!=null||!(ORIGIN+"/").equals(url))return;
                web.evaluateJavascript(script,ok->{
                    if(closed||tunnel!=null)return;
                    if(!"true".equals(ok)||!supported()){status.setText("请更新系统网页组件");return;}
                    WebMessagePortCompat[] ports=WebViewCompat.createWebMessageChannel(web);
                    tunnel=new DesktopTunnel(client,ports[0],NativeDesktop.this::receive,NativeDesktop.this::image);
                    WebViewCompat.postWebMessage(web,new WebMessageCompat("desktop",new WebMessagePortCompat[]{ports[1]}),Uri.parse(ORIGIN));
                });
            }
        });
        web.loadDataWithBaseURL(ORIGIN+"/",DOCUMENT,"text/html","UTF-8",null);
    }

    private void receive(JSONObject m){
        if(m.has("ready")){ready=true;if(!paused)start();return;}
        if(paused)return;
        if(m.has("status"))status.setText(m.optString("status"));
        if(m.has("metrics")){
            last=m.optString("metrics")+"  ·  "+m.optInt("w")+" × "+m.optInt("h")+"\n"+
                    m.optInt("kbps")+" kbps   "+m.optInt("fps")+" fps   丢包 "+m.optString("loss","—")+
                    "   往返 "+(m.isNull("rtt")?"—":m.optInt("rtt")+" ms");
            if(history.size()==30)history.removeFirst();
            history.addLast(m.optInt("fps")+" fps   "+m.optInt("kbps")+" kbps   "+(m.isNull("rtt")?"—":m.optInt("rtt")+" ms"));
        }
    }

    private void start(){
        if(!ready||paused||closed)return;
        boolean rtc=mode==2||sound||mic||camera;
        tunnel.send("{\"start\":true,\"auto\":"+(mode==0)+",\"rtc\":"+rtc+
                ",\"audio\":"+sound+",\"mic\":"+mic+",\"camera\":"+camera+",\"relative\":"+relative+"}");
        refreshMouse();
    }

    void refreshMouse(){
        if(closed)return;
        worker.execute(()->{
            try{
                String output=new DeviceSettings.Mouse(client.info(DeviceClient.Api.HID)).active;
                host.runOnUiThread(()->{
                    if(closed||tunnel==null)return;
                    relative="usb_rel".equals(output)||"relative".equals(output);
                    tunnel.send("{\"relative\":"+relative+"}");
                });
            }catch(Exception ignored){}
        });
    }

    private void snapshot(){
        if(!ready||requesting)return;
        requesting=true;
        tunnel.send("{\"snapshot\":true}");
        web.postDelayed(()->{if(requesting&&!closed){requesting=false;toast("请等待桌面画面稳定后重试");}},5000);
    }
    private void image(byte[] data){
        if(!requesting||data.length>48*1024*1024)return;
        requesting=false;
        worker.execute(()->{
            try {
                Bitmap bitmap=BitmapFactory.decodeByteArray(data,0,data.length);
                host.runOnUiThread(()->{if(!closed&&!paused&&bitmap!=null)capture.show(bitmap);});
            }catch(OutOfMemoryError error){host.runOnUiThread(()->toast("截图过大，请降低分辨率")); }
        });
    }

    private void toast(String text){if(!closed)Toast.makeText(host,text,Toast.LENGTH_SHORT).show();}
    private void options(){
        if(!ready||closed)return;
        String[] items={"重新连接","串流方式 · "+new String[]{"自动","Direct H.264","WebRTC"}[mode],
                "顺时针旋转 90°","切换适配 / 原始像素",sound?"关闭声音":"播放远端音频",
                mic?"关闭麦克风":"启用麦克风",camera?"关闭摄像头":"启用摄像头","性能记录 · 最近 30 秒","切换到设备网页"};
        new AlertDialog.Builder(host).setTitle(last).setItems(items,(d,i)->{
            switch(i){
                case 0:start();break;
                case 1:new AlertDialog.Builder(host).setTitle("串流方式")
                    .setSingleChoiceItems(new String[]{"自动回退","Direct H.264","WebRTC"},mode,(choice,index)->{
                        choice.dismiss();mode=index;
                        if(mode==1)sound=mic=camera=false;
                        start();
                    }).show();break;
                case 2:tunnel.send("{\"rotate\":true}");break;
                case 3:tunnel.send("{\"scale\":true}");break;
                case 4:sound=!sound;if(!sound)mic=false;start();break;
                case 5:case 6:media(i==5);break;
                case 7:new AlertDialog.Builder(host).setTitle("帧率 · 码率 · 往返时间")
                        .setItems(history.toArray(new String[0]),null).setPositiveButton("关闭",null).show();break;
                case 8:host.retry(scope);break;
            }
        }).show();
    }

    private void media(boolean audio){
        if(audio?mic:camera){if(audio)mic=false;else camera=false;start();return;}
        String permission=audio?android.Manifest.permission.RECORD_AUDIO:android.Manifest.permission.CAMERA;
        new AlertDialog.Builder(host).setTitle(audio?"将麦克风声音发送到远端？":"将摄像头画面发送到远端？")
                .setMessage("仅在设备支持 WebRTC 上行时生效。进入后台会停止发送。")
                .setNegativeButton("取消",null).setPositiveButton("继续",(d,i)->{
                    if(host.checkSelfPermission(permission)==android.content.pm.PackageManager.PERMISSION_GRANTED){
                        if(audio)mic=sound=true;else camera=true;
                        start();
                    }else host.requestPermissions(new String[]{permission},94);
                }).show();
    }

    void back(){
        if(!dead)web.evaluateJavascript(host.desktopBack(),result->{if(!closed&&!"true".equals(result))host.exitSession();});
    }

    void pause(){
        if(paused||closed)return;
        paused=true;
        mic=camera=false;
        requesting=false;
        if(tunnel!=null)tunnel.pause(true);
        web.onPause();
    }
    void resume(){
        if(!paused||closed)return;
        paused=false;
        web.onResume();
        if(tunnel!=null)tunnel.pause(false);
        start();
    }

    void dispose(){
        closed=true;
        worker.shutdownNow();
        capture.cancel(false);
        if(tunnel!=null)tunnel.close();
        client.close();
        container.removeView(web);
        web.destroy();
    }
}

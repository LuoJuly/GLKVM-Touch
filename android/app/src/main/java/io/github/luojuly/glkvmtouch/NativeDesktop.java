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
            "<style>html,body{margin:0;height:100%;background:transparent;overflow:hidden}body{display:grid;place-items:center}canvas{position:absolute;inset:0;margin:auto}</style>"+
            "<canvas id=desktop class=stream hidden></canvas>";
    final LinearLayout container;
    private final MainActivity host;
    final PageScope scope;
    final DeviceClient client;
    private final WebView web;
    private final FrameLayout stack;
    private NativeVideo video;
    private final ExecutorService settingsIO=Executors.newSingleThreadExecutor();
    private final DesktopCapture capture;
    private final DesktopRecording recording;
    private boolean background, pip;
    private final android.content.SharedPreferences preferences;
    private final TextView status;
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final ArrayDeque<String> history=new ArrayDeque<>();
    private final java.util.ArrayList<Double> delays=new java.util.ArrayList<>(), rates=new java.util.ArrayList<>();
    private final java.util.ArrayList<Double> fps=new java.util.ArrayList<>(), loss=new java.util.ArrayList<>();
    private static final String[] SHELF={"phrases","favorites","shelfOrder","custom"};
    private boolean shelfReady;
    private DesktopTunnel tunnel;
    private boolean ready,paused,closed,requesting,relative,dead;
    private boolean sound,mic,camera;
    private boolean performance,statusPending;
    private volatile BitratePolicy policy;
    private volatile int target;
    private boolean h264,adjusting;
    private int generation;
    private final java.util.ArrayDeque<String> events=new java.util.ArrayDeque<>();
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
        host.log.record(DiagnosticLog.Event.DESKTOP);
        preferences=host.getSharedPreferences("controls",0);
        container=new LinearLayout(host);
        container.setOrientation(LinearLayout.VERTICAL);
        capture=new DesktopCapture(host,assets.frame);
        recording=new DesktopRecording(host,this::toast);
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
        web.setBackgroundColor(0);
        web.setKeepScreenOn(true);
        stack=new FrameLayout(host);
        stack.setBackgroundColor(0xff000000);
        try{video=new NativeVideo(host,stack,message->{if(!closed&&!dead&&tunnel!=null)tunnel.send(message);},recording);}
        catch(RuntimeException|LinkageError unavailable){host.log.record(DiagnosticLog.Event.RECOVER);}
        stack.addView(web,MATCH_PARENT,MATCH_PARENT);
        container.addView(stack,new LinearLayout.LayoutParams(MATCH_PARENT,0,1));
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
                    tunnel=new DesktopTunnel(client,ports[0],NativeDesktop.this::receive,NativeDesktop.this::image,video);
                    WebViewCompat.postWebMessage(web,new WebMessageCompat("desktop",new WebMessagePortCompat[]{ports[1]}),Uri.parse(ORIGIN));
                });
            }
        });
        web.loadDataWithBaseURL(ORIGIN+"/",DOCUMENT,"text/html","UTF-8",null);
    }

    private void layout(){
        String key=client.deviceKey;
        tunnel.send("{\"display\":{\"wide\":"+preferences.getString(key+":wide","{}")+
                ",\"tall\":"+preferences.getString(key+":tall","{}")+"}}");
    }

    private static String online(JSONObject component,String yes,String no){
        return component!=null && component.opt("online") instanceof Boolean?
                (component.optBoolean("online")?yes:no):"—";
    }

    private void deviceStatus(){
        if(statusPending)return;
        statusPending=true;
        worker.execute(()->{
            JSONObject result=new JSONObject();
            try{
                JSONObject hid=client.info(DeviceClient.Api.HID);
                result.put("mouse",online(hid.optJSONObject("mouse"),"在线","离线"));
                result.put("keyboard",online(hid.optJSONObject("keyboard"),"在线","离线"));
            }catch(Exception ignored){}
            try{
                JSONObject info=client.info(DeviceClient.Api.STREAM);
                JSONObject stream=info.optJSONObject("streamer");
                result.put("hdmi",online((stream==null?info:stream).optJSONObject("source"),"已连接","未连接"));
            }catch(Exception ignored){}
            try{
                String value=Edid.normalize(client.info(DeviceClient.Api.EDID).optString("edid"));
                if(value!=null)result.put("edid",Edid.resolution(value));
            }catch(Exception ignored){}
            host.runOnUiThread(()->{
                statusPending=false;
                if(!closed)tunnel.send("{\"device\":"+result+"}");
            });
        });
    }

    private void restorePreferences(){
        settingsIO.execute(()->{
            JSONObject options=new JSONObject();
            boolean restored=false;
            try{
                options=new JSONObject(preferences.getString(client.deviceKey,"{}"));
                DeviceVault vault=DeviceVault.keyboard(host,client.deviceKey);
                if(vault.hasPassword()){
                    JSONObject saved=new JSONObject(vault.password());
                    for(String key:SHELF)options.put(key,saved.optJSONArray(key));
                }
                restored=true;
            }catch(Exception unavailable){host.runOnUiThread(()->toast("无法读取快捷键，已保留本机数据"));}
            String payload="{\"options\":"+options+"}";
            boolean safe=restored;
            host.runOnUiThread(()->{
                if(closed)return;
                shelfReady=safe;
                tunnel.send(payload);
                ready=true;
                if(!paused)start();
            });
        });
    }

    private void savePreferences(JSONObject options){
        if(!shelfReady){toast("本次无法保存偏好");return;}
        settingsIO.execute(()->{
            try{
                JSONObject saved=new JSONObject();
                for(String key:SHELF)saved.put(key,options.remove(key));
                DeviceVault.keyboard(host,client.deviceKey).remember(saved.toString());
                preferences.edit().putString(client.deviceKey,options.toString()).apply();
            }catch(Exception unavailable){host.runOnUiThread(()->toast("无法保存快捷键与偏好")); }
        });
    }

    private void receive(JSONObject m){
        if(m.has("record")){recording.event(m.optString("record"));return;}
        if(m.has("iceRequest")&&!paused){
            int ticket=m.optInt("iceRequest");
            worker.execute(()->{
                JSONObject ice=new JSONObject();
                try{ice=client.info(DeviceClient.Api.TURN);}catch(Exception ignored){}
                String data="{\"iceRequest\":"+ticket+",\"ice\":"+ice+"}";
                host.runOnUiThread(()->{if(!closed&&!paused)tunnel.send(data);});
            });
            return;
        }
        if(m.has("ready")){
            layout();
            restorePreferences();
            return;
        }
        if(paused)return;
        if(m.has("nativeId")&&video!=null){video.command(m,sound,mic,camera);return;}
        if(m.has("fallback"))host.log.record(DiagnosticLog.Event.RECOVER);
        if(m.optJSONObject("options")!=null)savePreferences(m.optJSONObject("options"));
        if(m.has("trends"))trends();
        if(m.has("typeText"))host.systemInput(scope);
        if(m.has("tools"))options();
        if(m.has("haptic"))web.performHapticFeedback("tick".equals(m.optString("haptic"))?
                android.view.HapticFeedbackConstants.CLOCK_TICK:android.view.HapticFeedbackConstants.VIRTUAL_KEY);
        if(m.has("deviceStatus"))deviceStatus();
        if(m.has("orientation"))layout();
        if(m.has("layout"))preferences.edit().putString(client.deviceKey+":"+m.optString("layout"),m.toString()).apply();
        if(m.has("status")){
            h264=false;
            stopAdaptation();
            String event=m.optString("status");
            if(event.contains("重连"))host.log.record(DiagnosticLog.Event.RETRY);
            else if(event.contains("失败"))host.log.record(DiagnosticLog.Event.FAILED);
            else if(event.startsWith("正在连接"))host.log.record(DiagnosticLog.Event.START);
            status.setText(event);
            if(events.size()==50)events.removeFirst();
            events.addLast(java.time.LocalTime.now().withNano(0)+"  "+event);
        }
        if(m.has("metrics")){
            h264="Direct H.264".equals(m.optString("metrics")) || "H264".equalsIgnoreCase(m.optString("codec"));
            if(policy!=null)adapt(m);
            last=m.optString("metrics")+"  ·  "+m.optInt("w")+" × "+m.optInt("h")+"\n"+
                    m.optInt("kbps")+" kbps   "+m.optInt("fps")+" fps   丢包 "+m.optString("loss","—")+
                    "   往返 "+(m.isNull("rtt")?"—":m.optInt("rtt")+" ms");
            if(history.size()==60){history.removeFirst();delays.remove(0);rates.remove(0);fps.remove(0);loss.remove(0);}
            delays.add(m.optDouble("rtt",Double.NaN));rates.add(m.optDouble("kbps",Double.NaN));
            fps.add(m.optDouble("fps",Double.NaN));loss.add(m.optDouble("lossPercent",Double.NaN));
            if(performance)status.setText(String.format(java.util.Locale.ROOT,"%d fps · %d kbps\n%s",
                    m.optInt("fps"),m.optInt("kbps"),m.isNull("rtt")?"—":m.optInt("rtt")+" ms"));
            history.addLast(m.optInt("fps")+" fps   "+m.optInt("kbps")+" kbps   "+(m.isNull("rtt")?"—":m.optInt("rtt")+" ms"));
        }
    }

    void stopAdaptation(){
        generation++;
        policy=null;
        target=0;
    }

    private void toggleAdaptation(){
        if(policy!=null){stopAdaptation();toast("已停止自动码率，保留当前设置");return;}
        if(!h264){toast("请等待 H.264 视频连接后再试");return;}
        int id=++generation;
        worker.execute(()->{
            try{
                BitratePolicy candidate=new BitratePolicy(new DeviceSettings.Stream(client.info(DeviceClient.Api.STREAM)));
                host.runOnUiThread(()->{
                    if(generation!=id||!h264||closed||paused)return;
                    new AlertDialog.Builder(host).setTitle("开启自动码率？")
                            .setMessage("会在 "+candidate.minimum+"–"+candidate.initial+" kbps 内修改设备的 H.264 码率，可能影响其他观看者。进入后台、打开设备管理或断开后停止，保留最后一次设置。")
                            .setNegativeButton("取消",null).setPositiveButton("开启",(d,i)->{
                                if(generation==id&&h264){policy=candidate;host.log.record(DiagnosticLog.Event.AUTO);}
                                else toast("连接状态已变化，请重试");
                            }).show();
                });
            }catch(java.io.IOException e){
                host.runOnUiThread(()->{if(generation==id)toast("无法读取可调的 H.264 码率");});
            }
        });
    }

    private void adapt(JSONObject metrics){
        if(!h264){stopAdaptation();toast("编码变化，已停止自动码率");return;}
        BitratePolicy current=policy;
        int requested=current.target(metrics.optInt("kbps"),metrics.optInt("rtt",-1),
                metrics.optDouble("lossPercent",-1),android.os.SystemClock.elapsedRealtime());
        target=requested;
        if(requested==0||adjusting)return;
        adjusting=true;
        worker.execute(()->{
            try{
                if(policy!=current)return;
                DeviceSettings.Stream before=new DeviceSettings.Stream(client.info(DeviceClient.Api.STREAM));
                if(!current.unchanged(before))throw new java.io.IOException();
                if(policy!=current||target!=requested)return;
                client.call(DeviceClient.Api.SET_STREAM,"h264_bitrate",Integer.toString(requested));
                Thread.sleep(500);
                DeviceSettings.Stream after=new DeviceSettings.Stream(client.info(DeviceClient.Api.STREAM));
                if(!current.matches(after,requested))throw new java.io.IOException();
                host.runOnUiThread(()->{
                    if(policy!=current)return;
                    current.confirm(requested,android.os.SystemClock.elapsedRealtime());
                    toast("码率已调整为 "+requested+" kbps");
                });
            }catch(java.io.IOException|InterruptedException e){
                host.runOnUiThread(()->{
                    if(policy==current){stopAdaptation();toast("参数变化或无法确认，已停止自动码率");}
                });
            }finally{host.runOnUiThread(()->adjusting=false);}
        });
    }

    private void start(){
        if(!ready||paused||closed)return;
        stopAdaptation();
        boolean rtc=mode==2||sound||mic||camera;
        tunnel.send("{\"start\":true,\"native\":"+(video!=null)+",\"auto\":"+(mode==0)+",\"rtc\":"+rtc+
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
        host.log.record(DiagnosticLog.Event.SNAPSHOT);
        requesting=true;
        if(video==null||!video.snapshot(bitmap->{
            if(requesting&&!closed&&!paused){requesting=false;capture.show(bitmap);}
        }))tunnel.send("{\"snapshot\":true}");
        web.postDelayed(()->{if(requesting&&!closed){requesting=false;toast("请等待桌面画面稳定后重试");}},5000);
    }
    private void image(byte[] data){
        if(data.length>0&&data[0]==82){recording.write(data);return;}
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
    private void trends(){
        Dashboard sheet=new Dashboard(host,"趋势与诊断");
        sheet.note("最近 60 次采样 · 缺失数据保留空白");
        sheet.plot("网络往返","ms",delays,host.tint);
        sheet.plot("视频码率","kbps",rates,0xff17a886);
        sheet.plot("帧率","fps",fps,0xffbc7a20);
        sheet.plot("丢包率","%",loss,0xffd46668);
        sheet.action(performance?"关闭性能小窗":"开启性能小窗",()->action(12));
        sheet.action(policy==null?"开启自动码率":"停止自动码率",this::toggleAdaptation);
        sheet.action("查看采样明细",()->new AlertDialog.Builder(host).setTitle("帧率 · 码率 · 往返时间")
                .setItems(history.toArray(new String[0]),null).setPositiveButton("关闭",null).show());
        sheet.action("本次连接日志",()->action(13));
        sheet.action("运行日志",host.log::show);
        sheet.show();
    }
    private void options(){
        if(!ready||closed)return;
        String[] items={"重新连接","串流方式 · "+new String[]{"自动","Direct H.264","WebRTC"}[mode],
                "顺时针旋转 90°","显示比例",sound?"关闭声音":"播放远端音频",
                mic?"关闭麦克风":"启用麦克风",camera?"关闭摄像头":"启用摄像头","性能记录 · 最近 60 次采样","切换到设备网页",
                recording.active?"停止并导出录屏":"录制远程画面","进入画中画",background?"关闭后台收听":"开启后台收听",
                performance?"关闭性能小窗":"开启性能小窗","连接日志",policy==null?"开启自动码率":"停止自动码率"};
        Dashboard sheet=new Dashboard(host,"画面与媒体");
        sheet.note(last);
        sheet.group("桌面");
        for(int i:new int[]{1,2,3,9,10})sheet.action(items[i],()->action(i));
        sheet.group("声音与摄像头");
        for(int i:new int[]{4,5,6,11})sheet.action(items[i],()->action(i));
        sheet.group("连接");
        sheet.action("趋势与诊断",this::trends);
        for(int i:new int[]{0,8})sheet.action(items[i],()->action(i));
        sheet.show();
    }
    private void action(int i){
            if(closed||paused)return;
            switch(i){
                case 0:start();break;
                case 1:new AlertDialog.Builder(host).setTitle("串流方式")
                    .setSingleChoiceItems(new String[]{"自动回退","Direct H.264","WebRTC"},mode,(choice,index)->{
                        choice.dismiss();mode=index;
                        if(mode==1){stopAudio();sound=mic=camera=false;}
                        start();
                    }).show();break;
                case 2:tunnel.send("{\"rotate\":true}");break;
                case 3:new AlertDialog.Builder(host).setTitle("显示比例")
                        .setItems(new String[]{"自适应","最佳画质","原始像素"},(dialog,index)->
                                tunnel.send("{\"scaleMode\":"+index+"}")).show();break;
                case 14:toggleAdaptation();break;
                case 4:sound=!sound;if(!sound){mic=false;stopAudio();}start();break;
                case 5:case 6:media(i==5);break;
                case 8:host.retry(scope);break;
                case 9:recording.toggle(tunnel,video);break;
                case 12:performance=!performance;if(!performance)status.setText("连接状态");break;
                case 13:
                    String log=String.join("\n",events)+"\n"+String.join("\n",history);
                    new AlertDialog.Builder(host).setTitle("本次会话 · 不含地址和输入").setMessage(log)
                            .setNegativeButton("关闭",null).setNeutralButton("清空",(x,w)->{events.clear();history.clear();rates.clear();delays.clear();fps.clear();loss.clear();})
                            .setPositiveButton("复制",(x,w)->host.getSystemService(android.content.ClipboardManager.class)
                                    .setPrimaryClip(android.content.ClipData.newPlainText("GLKVM",log))).show();
                    break;
                case 10:
                    if(mic||camera||recording.active){toast("请先关闭麦克风、摄像头和录屏");break;}
                    try{
                        android.graphics.Rect bounds=new android.graphics.Rect();
                        web.getGlobalVisibleRect(bounds);
                        pip=host.enterPictureInPictureMode(new android.app.PictureInPictureParams.Builder().setSourceRectHint(bounds)
                            .setAspectRatio(new android.util.Rational(16,9)).build());
                        if(!pip)toast("设备未开启画中画");
                    }catch(IllegalStateException|SecurityException e){pip=false;toast("设备未开启画中画");}
                    break;
                case 11:
                    if(background)stopAudio();
                    else{
                        try{
                            host.startForegroundService(new android.content.Intent(host,AudioService.class));
                            background=sound=true;mic=camera=false;start();
                        }catch(IllegalStateException|SecurityException e){toast("系统未允许后台播放");}
                    }
                    break;
            }
    }

    private void stopAudio(){
        if(background)host.stopService(new android.content.Intent(host,AudioService.class));
        background=false;
    }

    void picture(boolean active){
        pip=active;
        container.getChildAt(0).setVisibility(active?View.GONE:View.VISIBLE);
        if(tunnel!=null)tunnel.send("{\"hideControls\":"+active+"}");
    }
    void allowMedia(String permission){
        if(android.Manifest.permission.RECORD_AUDIO.equals(permission))mic=sound=true;
        if(android.Manifest.permission.CAMERA.equals(permission))camera=true;
        if(!paused)start();
    }

    private void media(boolean audio){
        stopAudio();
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

    boolean canExit(){return dead||recording.canExit(tunnel);}
    void pause(){
        stopAdaptation();
        recording.foreground(false);
        if(paused||closed)return;
        if(tunnel!=null&&recording.active&&!recording.stopNative())tunnel.send("{\"endRecord\":true}");
        if((background||pip)&&!mic&&!camera)return;
        paused=true;
        mic=camera=false;
        requesting=false;
        if(tunnel!=null)tunnel.pause(true);
        if(video!=null)video.stop();
        web.onPause();
    }
    void resume(){
        recording.foreground(true);
        if(!paused||closed)return;
        paused=false;
        web.onResume();
        if(tunnel!=null)tunnel.pause(false);
        start();
    }

    void dispose(){
        host.log.record(DiagnosticLog.Event.EXIT);
        stopAdaptation();
        closed=true;
        stopAudio();
        recording.close();
        if(video!=null)video.close();
        settingsIO.shutdown();
        worker.shutdownNow();
        capture.cancel(false);
        if(tunnel!=null)tunnel.close();
        client.close();
        stack.removeView(web);
        web.destroy();
    }
}

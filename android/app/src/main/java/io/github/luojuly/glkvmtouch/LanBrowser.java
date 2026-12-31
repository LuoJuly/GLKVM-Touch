package io.github.luojuly.glkvmtouch;

import android.app.AlertDialog;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.widget.*;
import java.util.*;
import java.util.function.Consumer;

/** Advertised services only. Never probe addresses, log in or auto-select a result. */
final class LanBrowser {
    private final MainActivity host;
    private final NsdManager nsd;
    private final List<NsdManager.DiscoveryListener> scans=new ArrayList<>();
    private final ArrayDeque<NsdServiceInfo> queue=new ArrayDeque<>();
    private final Set<String> shown=new HashSet<>();
    private boolean resolving,closed;
    private final LinearLayout body;
    private final AlertDialog dialog;
    private final Consumer<PageScope> select;
    LanBrowser(MainActivity host,Consumer<PageScope> action){
        this.host=host;select=action;
        nsd=host.getSystemService(NsdManager.class);
        ScrollView scroll=new ScrollView(host);
        body=new LinearLayout(host);body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(host.dp(20),host.dp(10),host.dp(20),host.dp(12));
        body.addView(host.label("查找同一网络下发布服务的 GLKVM、PiKVM 或 Comet。选择后请核对地址和证书。",14,host.sub,false));
        scroll.addView(body);
        dialog=new AlertDialog.Builder(host).setTitle("查找本地设备").setView(scroll)
                .setNegativeButton("关闭",null).setOnDismissListener(d->close()).show();
        for(String type:new String[]{"_glkvm._tcp.","_pikvm._tcp.","_https._tcp.","_http._tcp."}){
            NsdManager.DiscoveryListener scan=new NsdManager.DiscoveryListener(){
                public void onStartDiscoveryFailed(String t,int error){}
                public void onStopDiscoveryFailed(String t,int error){}
                public void onDiscoveryStarted(String t){}
                public void onDiscoveryStopped(String t){}
                public void onServiceLost(NsdServiceInfo info){}
                public void onServiceFound(NsdServiceInfo info){
                    String name=info.getServiceName().toLowerCase(Locale.ROOT);
                    if(type.contains("kvm")||name.contains("kvm")||name.contains("comet"))host.runOnUiThread(()->{
                        if(!closed&&queue.size()<50){queue.add(info);next();}
                    });
                }
            };
            try{nsd.discoverServices(type,NsdManager.PROTOCOL_DNS_SD,scan);scans.add(scan);}
            catch(RuntimeException ignored){}
        }
        body.postDelayed(()->{
            if(!closed&&shown.isEmpty())body.addView(host.label("暂未发现设备。可返回手动输入内网地址。",14,host.sub,false));
        },6000);
    }
    private void next(){
        if(resolving||closed||queue.isEmpty())return;
        resolving=true;
        try{
            nsd.resolveService(queue.remove(),new NsdManager.ResolveListener(){
                public void onResolveFailed(NsdServiceInfo info,int error){host.runOnUiThread(()->{resolving=false;next();});}
                public void onServiceResolved(NsdServiceInfo info){host.runOnUiThread(()->{
                    if(closed)return;
                    resolving=false;
                    next();
                    if(info.getHost()==null)return;
                    String address=info.getHost().getHostAddress();
                    if(info.getServiceType().contains("_https")&&info.getPort()!=443)address+=":"+info.getPort();
                    PageScope scope=PageScope.local(address);
                    if(scope!=null&&shown.add(scope.startUrl)){
                        body.addView(host.button(RecentDevices.cleanName(info.getServiceName())+"\n"+scope.startUrl,
                            host.ink,host.paper,()->{close();select.accept(scope);}));
                    }
                });}
            });
        }catch(RuntimeException e){resolving=false;body.post(this::next);}
    }
    void close(){
        if(closed)return;
        closed=true;
        for(var scan:scans)try{nsd.stopServiceDiscovery(scan);}catch(RuntimeException ignored){}
        dialog.dismiss();
    }
}

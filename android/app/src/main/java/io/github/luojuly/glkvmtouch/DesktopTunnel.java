package io.github.luojuly.glkvmtouch;

import android.os.Handler;
import android.os.Looper;
import androidx.webkit.WebMessageCompat;
import androidx.webkit.WebMessagePortCompat;
import okhttp3.Response;
import okhttp3.WebSocket;
import okhttp3.WebSocketListener;
import okio.ByteString;
import org.json.JSONObject;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

/** The local renderer selects only a channel, never a URL, token or header. */
@android.annotation.SuppressLint("RequiresFeature") // Constructed only after NativeDesktop.supported() checks every port feature.
final class DesktopTunnel extends WebMessagePortCompat.WebMessageCallbackCompat {
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Map<DeviceClient.Channel,Link> links = new EnumMap<>(DeviceClient.Channel.class);
    private final DeviceClient client;
    private final WebMessagePortCompat port;
    private final Consumer<JSONObject> events;
    private final Consumer<byte[]> capture;
    private final NativeVideo video;
    private boolean closed, paused;

    DesktopTunnel(DeviceClient client, WebMessagePortCompat port, Consumer<JSONObject> events, Consumer<byte[]> capture,NativeVideo video) {
        this.video=video;
        this.client=client;
        this.port=port;
        this.events=events;
        this.capture=capture;
        port.setWebMessageCallback(this);
    }

    void send(String json) {
        if (!closed) port.postMessage(new WebMessageCompat(json));
    }

    void pause(boolean value) {
        paused=value;
        if (paused) {
            send("{\"stop\":true}");
            for(Link link:links.values()) link.shutdown();
            links.clear();
        }
    }

    void close() {
        if (closed) return;
        pause(true);
        closed=true;
        port.close();
        main.removeCallbacksAndMessages(null);
    }

    @Override public void onMessage(WebMessagePortCompat source, WebMessageCompat packet) {
        if (closed) return;
        if (packet.getType()==WebMessageCompat.TYPE_ARRAY_BUFFER) {
            byte[] bytes=packet.getArrayBuffer();
            if (!paused || bytes.length>0&&bytes[0]==82) capture.accept(bytes);
            return;
        }
        String text=packet.getData();
        if(text==null||text.length()>262144)return;
        try {
            JSONObject m=new JSONObject(text);
            if(!m.has("id")&&!m.has("ack")) {events.accept(m);return;}
            if(paused)return;
            int id=m.optInt("id",m.optInt("ack",-1));
            if(id<=0)return;
            if(m.has("open")){
                DeviceClient.Channel channel=DeviceClient.Channel.valueOf(m.getString("open"));
                Link prior=links.remove(channel);
                if(prior!=null)prior.shutdown();
                Link link=new Link(channel,id);
                links.put(channel,link);
                try {link.socket=client.connect(channel,link);}
                catch(IOException failed){link.end();}
                return;
            }
            Link target=null;
            for(Link link:links.values())if(link.id==id)target=link;
            if(target==null)return;
            if(m.has("ack")){target.frames.release();return;}
            if(m.has("close")){target.end();return;}
            String payload=m.getString("wire");
            if(!target.transmit(payload))target.end();
        }catch(org.json.JSONException | IllegalArgumentException ignored){ }
    }

    private final class Link extends WebSocketListener {
        final DeviceClient.Channel channel;
        final int id;
        final Semaphore frames = new Semaphore(6);
        final Map<String,String> releases=new HashMap<>();
        WebSocket socket;
        volatile boolean stopped;
        Link(DeviceClient.Channel channel,int id){this.channel=channel;this.id=id;}

        boolean transmit(String text) throws org.json.JSONException {
            if(channel==DeviceClient.Channel.VIDEO && "heartbeat".equals(text))
                return socket.send(ByteString.of((byte)0));
            JSONObject payload=new JSONObject(text);
            if(channel==DeviceClient.Channel.INPUT){
                String kind=payload.optString("event_type");
                if(!kind.matches("ping|key|mouse_(move|relative|button|wheel)"))return false;
                if(kind.equals("key")||kind.equals("mouse_button")){
                    JSONObject event=payload.getJSONObject("event");
                    String key=kind+":"+event.getString(kind.equals("key")?"key":"button");
                    if(event.getBoolean("state")){
                        event.put("state",false);
                        releases.put(key,payload.toString());
                    }else releases.remove(key);
                }
            }
            return socket.send(text);
        }

        void shutdown(){
            stopped=true;
            if(socket!=null){
                for(String release:releases.values())socket.send(release);
                socket.close(1000,"");
            }
        }
        void end(){
            if(stopped||links.get(channel)!=this)return;
            links.remove(channel);
            shutdown();
            send("{\"event\":\"close\",\"id\":"+id+"}");
        }
        @Override public void onOpen(WebSocket ws,Response response){
            main.post(()->{if(!stopped)send("{\"event\":\"open\",\"id\":"+id+"}");});
        }
        @Override public void onMessage(WebSocket ws,String value){
            if(value.length()>262144){main.post(this::end);return;}
            main.post(()->{if(!stopped)send("{\"event\":\"message\",\"id\":"+id+",\"data\":"+JSONObject.quote(value)+"}");});
        }
        @Override public void onMessage(WebSocket ws,ByteString value){
            if(channel!=DeviceClient.Channel.VIDEO || value.size()>8388608 || value.size()==0)return;
            if(stopped||video!=null&&video.accept(id,value))return;
            try {
                if(!frames.tryAcquire(2,TimeUnit.SECONDS)){main.post(this::end);return;}
            }catch(InterruptedException e){Thread.currentThread().interrupt();main.post(this::end);return;}
            byte[] packet=ByteBuffer.allocate(value.size()+4).putInt(id).put(value.asByteBuffer()).array();
            main.post(()->{if(!stopped)port.postMessage(new WebMessageCompat(packet));});
        }
        @Override public void onClosing(WebSocket ws,int code,String reason){main.post(this::end);}
        @Override public void onFailure(WebSocket ws,Throwable error,Response response){main.post(this::end);}
    }
}

package io.github.luojuly.glkvmtouch;

import okhttp3.Cookie;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import static io.github.luojuly.glkvmtouch.DeviceClient.Failure;

/** Single-use cloud entry. Scope routing cookies to this host, never the user's browser or another device. */
final class CloudRelay {
    private final HttpUrl entry;
    private final List<Cookie> cookies=new ArrayList<>();

    CloudRelay(String raw) throws Failure {
        if(!PageScope.cloud().allows(raw))throw rejected();
        entry=HttpUrl.get(raw).newBuilder().fragment(null).build();
    }
    String host(){return entry.host();}
    private static Failure rejected(){return new Failure("无法验证云端设备路由，请重新获取地址。");}
    private synchronized void absorb(Response response){
        for(Cookie value:Cookie.parseAll(response.request().url(),response.headers())){
            if("auth_token".equalsIgnoreCase(value.name()))continue;
            cookies.removeIf(c->c.name().equals(value.name())&&c.path().equals(value.path()));
            if(value.expiresAt()>System.currentTimeMillis()&&cookies.size()<48)cookies.add(value);
        }
    }
    synchronized String cookie(HttpUrl url,String session){
        List<String> parts=new ArrayList<>();
        for(Cookie c:cookies)if(c.matches(url)&&entry.host().equals(url.host())&&c.expiresAt()>System.currentTimeMillis())
            parts.add(c.name()+"="+c.value());
        if(session!=null)parts.add("auth_token="+session);
        return String.join("; ",parts);
    }
    private Response fetch(OkHttpClient client,HttpUrl url) throws IOException{
        if(Thread.currentThread().isInterrupted())throw new IOException();
        Request.Builder req=new Request.Builder().url(url).header("Cache-Control","no-store");
        String route=cookie(url,null);
        if(!route.isEmpty())req.header("Cookie",route);
        Response response=client.newCall(req.build()).execute();
        absorb(response);
        return response;
    }
    HttpUrl resolve(OkHttpClient client) throws IOException{
        HttpUrl page=entry;
        for(int redirects=0;;redirects++){
            try(Response response=fetch(client,page)){
                if(response.isSuccessful())break;
                String location=response.header("Location");
                if(!response.isRedirect()||location==null||redirects>=5)throw rejected();
                HttpUrl next=page.resolve(location);
                if(next==null||!PageScope.cloud().sameSource(entry.toString(),next.toString()))throw rejected();
                page=next.newBuilder().fragment(null).build();
            }
        }
        HttpUrl root=entry.resolve("/");
        HttpUrl prefix=page.resolve(".");
        if(prefix!=null&&!prefix.equals(root)&&safe(prefix)&&probe(client,prefix))return prefix;
        if(root!=null&&probe(client,root))return root;
        throw rejected();
    }
    private boolean safe(HttpUrl prefix){
        List<String> parts=prefix.pathSegments();
        if("connect".equalsIgnoreCase(parts.get(0)))return false;
        for(int i=0;i<parts.size()-1;i++)if(!parts.get(i).matches("[a-zA-Z0-9._~:@!$&'()*+,;=-]+"))return false;
        return true;
    }
    private boolean probe(OkHttpClient client,HttpUrl base)throws IOException{
        for(String path:new String[]{"api/init/is_inited","api/auth/check"}){
            try(Response r=fetch(client,base.resolve(path))){
                if(r.code()==404||r.code()==405)continue;
                if(r.body()==null||r.body().source().request(65537))throw rejected();
                JSONObject raw=new JSONObject(r.body().string()),result=raw.getJSONObject("result");
                boolean ok=Boolean.TRUE.equals(raw.opt("ok"));
                if(path.startsWith("api/init/")){
                    if(r.code()==200&&ok&&result.opt("is_inited") instanceof Boolean)return true;
                }else if((r.code()==200&&ok)||((r.code()==401||r.code()==403)&&Boolean.FALSE.equals(raw.opt("ok"))
                        &&!result.optString("error").isEmpty()))return true;
                throw rejected();
            }catch(JSONException e){throw rejected();}
        }
        return false;
    }
}

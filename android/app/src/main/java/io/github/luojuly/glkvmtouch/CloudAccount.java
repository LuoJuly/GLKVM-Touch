package io.github.luojuly.glkvmtouch;

import okhttp3.*;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import javax.crypto.Cipher;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.spec.X509EncodedKeySpec;
import java.util.*;
import java.util.concurrent.TimeUnit;
import static io.github.luojuly.glkvmtouch.DeviceClient.Failure;

/** China service API. The cloud session is never sent to the device or to the renderer. */
final class CloudAccount implements AutoCloseable {
    private static final String PUBLIC_KEY="MFwwDQYJKoZIhvcNAQEBBQADSwAwSAJBAItoR8lrBZ/ZaJZ3XvvgP8I31ImaTwbEPzPElmIZAasWoAzw3InqMVyeL7rTlFS3TFz3HMKBnrFlr463Bu19Tz0CAwEAAQ==";
    private final OkHttpClient http;
    private final String id;
    private volatile String token="",pending="";
    private volatile boolean closed;
    CloudAccount(String id,OkHttpClient.Builder builder) {
        this.id=id;
        http=builder.followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false)
                .callTimeout(20,TimeUnit.SECONDS).build();
    }
    static String encrypt(String value)throws Failure{
        byte[] bytes=value.getBytes(StandardCharsets.UTF_8);
        try {
            var key=KeyFactory.getInstance("RSA").generatePublic(new X509EncodedKeySpec(Base64.getDecoder().decode(PUBLIC_KEY)));
            Cipher c=Cipher.getInstance("RSA/ECB/PKCS1Padding");
            c.init(Cipher.ENCRYPT_MODE,key);
            return Base64.getEncoder().encodeToString(c.doFinal(bytes));
        }catch(GeneralSecurityException e){throw new Failure("无法生成云端登录请求，请检查输入长度或改用网页。");}
        finally{Arrays.fill(bytes,(byte)0);}
    }
    private static Failure bad(){return new Failure("云端响应异常，请稍后重试。");}
    private static Failure expired(){return new Failure("云端登录已失效，请重新登录。",true);}
    private JSONObject request(String path,JSONObject body,String... query)throws IOException,JSONException{
        if(closed||Thread.currentThread().isInterrupted())throw new IOException();
        HttpUrl.Builder url=HttpUrl.get("https://api.glkvm.cn/").newBuilder().addPathSegments(path);
        for(int i=0;i<query.length;i+=2)url.addQueryParameter(query[i],query[i+1]);
        Request.Builder request=new Request.Builder().url(url.build()).header("token",token)
            .header("signature",encrypt(Long.toString(System.currentTimeMillis()))).header("Cache-Control","no-store");
        if(body!=null)request.post(RequestBody.create(body.toString(),MediaType.get("application/json")));
        if(path.endsWith("/login"))request.header("version","1.8.2");
        try(Response response=http.newCall(request.build()).execute()){
            if(response.code()==401)throw expired();
            if(closed||!response.isSuccessful()||response.body()==null||response.body().source().request(2097153))throw bad();
            JSONObject raw=new JSONObject(response.body().string());
            if(!(raw.opt("code") instanceof Number))throw bad();
            switch(raw.getInt("code")){
                case 0:return raw;
                case -2010:if(path.endsWith("/login"))return raw;throw bad();
                case 10000002:case -1002:case -1010:case -1011:throw expired();
                case 10000007:throw new Failure("需要图形验证码，请改用云端网页。");
                default:throw new Failure("云端拒绝请求（"+raw.getInt("code")+"），请检查账号或验证码。");
            }
        }
    }
    private static String extract(JSONObject raw)throws Failure{
        Object info=raw.opt("info");
        Object value=info instanceof JSONObject?((JSONObject)info).opt("token"):info;
        if(!(value instanceof String)||!DeviceClient.validToken((String)value))throw bad();
        return (String)value;
    }
    boolean login(String username,String password)throws IOException,JSONException{
        pending=token="";
        if(username.trim().isEmpty()||password.isEmpty())throw new Failure("请填写账号和密码。");
        JSONObject raw=request("cloud-basic/cloud/v4/auth/login",new JSONObject().put("name",username.trim())
                .put("password",encrypt(password)).put("loginType","kvmWeb").put("deviceId",id)
                .put("businessType","kvm").put("deviceType","web").put("osType","android").put("appId",3));
        if(raw.getInt("code")==-2010){pending=extract(raw);return false;}
        token=extract(raw);return true;
    }
    void otp(String code)throws IOException,JSONException{
        if(pending.isEmpty()||!code.matches("[0-9]{6}"))throw new Failure("请填写 6 位验证码。");
        token=extract(request("cloud-basic/cloud/v2/user/check",new JSONObject().put("token",pending)
                .put("code",code).put("flag",false).put("loginDevice","kvmWeb")));
        pending="";
    }
    void restore(String value)throws Failure{
        if(value==null||!DeviceClient.validToken(value))throw expired();
        token=value;
    }
    String session(){return token;}
    static final class Device {
        final String name,mac,model,status;
        Device(JSONObject item){
            mac=item.optString("mac","").trim();
            name=item.optString("deviceName",item.optString("name",mac)).replaceAll("[\\p{C}]"," ");
            status=item.optString("displayStatus","");model=item.optString("model","");
        }
    }
    List<Device> devices()throws IOException,JSONException{
        if(token.isEmpty())throw expired();
        Object info=request("sdwan/web-kvm/device",null,"searchText","","sort","deviceBindTime:desc").opt("info");
        if(info==null||info==JSONObject.NULL)return new ArrayList<>();
        if(info instanceof JSONObject){
            JSONObject object=(JSONObject)info;
            info=object.has("list")?object.opt("list"):object.opt("records");
        }
        if(!(info instanceof JSONArray))throw bad();
        List<Device> result=new ArrayList<>();
        JSONArray rows=(JSONArray)info;
        for(int i=0;i<rows.length();i++){
            if(rows.optJSONObject(i)==null)continue;
            Device d=new Device(rows.optJSONObject(i));
            if(d.mac.matches("[A-Fa-f0-9:-]{12,17}"))result.add(d);
        }
        if(rows.length()>0&&result.isEmpty())throw bad();
        return result;
    }
    CloudRelay relay(Device d)throws IOException,JSONException{
        if(token.isEmpty())throw expired();
        return new CloudRelay(request("sdwan/web-kvm/device/access",null,"mac",d.mac).getJSONObject("info").getString("url"));
    }
    @Override public void close(){closed=true;token=pending="";http.dispatcher().cancelAll();}
}

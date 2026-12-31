package io.github.luojuly.glkvmtouch;

import org.json.JSONException;
import org.json.JSONObject;
import org.json.JSONTokener;

import java.io.Closeable;
import java.io.IOException;
import java.net.Proxy;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.TimeUnit;

import okhttp3.Cookie;
import okhttp3.HttpUrl;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.Response;
import okhttp3.ResponseBody;

/** One user-selected HTTPS origin. No redirects, system cookie jar, credentials or retries. */
final class DeviceClient implements Closeable {
    enum Api {
        LOGIN("auth/login", true), HID("hid"), MOUSE("hid/set_params", true), TYPE("hid/print", true),
        MODEL("upgrade/version"), EDID("upgrade/get_edid"), PRESETS("upgrade/edid_list"),
        WRITE_EDID("upgrade/edid", true), STREAM("streamer"), SET_STREAM("streamer/set_params", true),
        PRIVACY("system/get_param"), SET_PRIVACY("system/set_param", true),
        ATX("atx"), POWER("atx/click", true), FINGER("fingerbot/exist"), PRESS("fingerbot/click"),
        HOSTS("wol/list"), WAKE("wol/wake", true), TURN("turn/get_turn"),
        DISK("msd"), SELECT("msd/set_params",true), ATTACH("msd/set_connected",true),
        REMOVE("msd/remove",true), UPLOAD("msd/write",true), DOWNLOAD("msd/read");
        final String path;
        final boolean post;
        Api(String path) { this(path, false); }
        Api(String path, boolean post) { this.path = "api/" + path; this.post = post; }
    }

    static final class Failure extends IOException {
        final boolean expired;
        Failure(String message) { this(message, false); }
        Failure(String message, boolean expired) { super(message); this.expired = expired; }
    }

    private static final int MAX_RESPONSE = 1024 * 1024;
    private static final MediaType FORM = MediaType.get("application/x-www-form-urlencoded");
    private volatile HttpUrl origin;
    private final CloudRelay relay;
    final String deviceKey;
    private final OkHttpClient http;
    private volatile String token;
    private volatile boolean closed;

    DeviceClient(PageScope scope) { this(scope, new OkHttpClient.Builder()); }

    DeviceClient(PageScope scope, OkHttpClient.Builder builder) {
        this(scope,null,null,builder);
    }

    DeviceClient(PageScope scope, CloudRelay route, String mac, OkHttpClient.Builder builder) {
        if (scope == null || (route==null ? scope.mode!=PageScope.Mode.LOCAL :
                scope.mode!=PageScope.Mode.CLOUD || mac==null || mac.isEmpty())) throw new IllegalArgumentException();
        relay=route;
        deviceKey=route==null?scope.startUrl:"cloud:"+mac;
        origin = route==null ? HttpUrl.get(scope.startUrl) : null;
        http = builder.proxy(Proxy.NO_PROXY).followRedirects(false).followSslRedirects(false)
                .retryOnConnectionFailure(false).cookieJar(okhttp3.CookieJar.NO_COOKIES)
                .addNetworkInterceptor(chain -> {
                    // A 503 with Retry-After: 0 can replay a mutation even when connection retries are off.
                    Response response = chain.proceed(chain.request());
                    return response.code() == 503 ? response.newBuilder().removeHeader("Retry-After").build() : response;
                })
                .connectTimeout(8, TimeUnit.SECONDS).readTimeout(15, TimeUnit.SECONDS)
                .callTimeout(20, TimeUnit.SECONDS).build();
    }

    private static String escape(String value) {
        try {
            return URLEncoder.encode(value, "UTF-8").replace("+", "%20").replace("*", "%2A").replace("%7E", "~");
        } catch (java.io.UnsupportedEncodingException impossible) { throw new AssertionError(impossible); }
    }

    void login(String password) throws IOException {
        if (password == null || password.isEmpty()) throw new Failure("请输入设备管理员密码。");
        token = null;
        if (relay!=null && origin==null) origin=relay.resolve(http);
        byte[] form = ("user=admin&passwd=" + escape(password) + "&expire=0").getBytes(StandardCharsets.UTF_8);
        try {
            exchange(Api.LOGIN, RequestBody.create(form, FORM));
        } finally {
            java.util.Arrays.fill(form, (byte) 0);
        }
    }

    boolean authenticated() { return !closed && token != null; }

    Object call(Api api, String... query) throws IOException {
        if (api == Api.LOGIN || api == Api.TYPE || api == Api.WRITE_EDID) throw new IllegalArgumentException();
        return exchange(api, api.post ? RequestBody.create(new byte[0], null) : null, query);
    }

    JSONObject info(Api api, String... query) throws IOException {
        Object result = call(api, query);
        if (!(result instanceof JSONObject)) throw invalid();
        return (JSONObject) result;
    }

    void type(String text) throws IOException {
        if (text == null || text.length() > 1024 || !text.matches("[ -~]+"))
            throw new Failure("仅支持 1–1024 个可打印的英文键盘字符。不能包含换行或制表符。");
        exchange(Api.TYPE, RequestBody.create(text, MediaType.get("text/plain; charset=utf-8")));
    }

    void writeEdid(String code) throws IOException {
        if (code == null || !code.equals(Edid.normalize(code))) throw invalid();
        exchange(Api.WRITE_EDID, RequestBody.create("edid=" + code, FORM));
    }

    private Object exchange(Api api, RequestBody body, String... query) throws IOException {
        if (closed || Thread.currentThread().isInterrupted()) throw new IOException();
        if (query.length % 2 != 0) throw new IllegalArgumentException();
        HttpUrl.Builder url = origin.newBuilder().addPathSegments(api.path);
        for (int i = 0; i < query.length; i += 2) url.addQueryParameter(query[i], query[i+1]);
        Request.Builder request = new Request.Builder().url(url.build()).header("Accept", "application/json")
                .header("Cache-Control", "no-store");
        boolean login = api == Api.LOGIN;
        if (!login) {
            String session = token;
            if (session == null) throw expired();
            request.header("token", session).header("Cookie", cookies(url.build(),session));
        } else if(relay!=null) {
            String route=cookies(url.build(),null);
            if(!route.isEmpty()) request.header("Cookie",route);
            request.header("Origin","https://"+origin.host()).header("Referer",origin.toString());
        }
        if (body != null) request.post(body);
        Request outbound = request.build();
        okhttp3.Call call = http.newCall(outbound);
        if (api == Api.TYPE) call.timeout().timeout(60, TimeUnit.SECONDS);
        if (api == Api.TURN) call.timeout().timeout(8, TimeUnit.SECONDS);
        try (Response response = call.execute()) {
            int status = response.code();
            if (closed || Thread.currentThread().isInterrupted()) throw new IOException();
            if (status == 401 || status == 403) {
                token = null;
                throw login ? new Failure("管理员登录被拒绝，请检查密码。") : expired();
            }
            if (status == 429) throw new Failure("请求过于频繁，请稍后再试。");
            if (status >= 300 && status < 400) throw new Failure("已阻止设备接口重定向。");
            if (!response.isSuccessful()) throw new Failure("设备接口不可用（HTTP " + status + "）。");
            ResponseBody data = response.body();
            if (data == null || data.contentLength() > MAX_RESPONSE || data.source().request(MAX_RESPONSE + 1L))
                throw invalid();
            Object raw = new JSONTokener(data.string()).nextValue();
            if (api == Api.PRESETS && raw instanceof org.json.JSONArray) return raw;
            if (!(raw instanceof JSONObject)) throw invalid();
            JSONObject root = (JSONObject) raw;
            JSONObject result = root.optJSONObject("result");
            if (login) {
                if (Boolean.TRUE.equals(root.opt("two_step_required")) ||
                        (result != null && Boolean.TRUE.equals(result.opt("two_step_required"))))
                    throw new Failure("设备需要两步验证，请改用网页版登录。");
                if (!Boolean.TRUE.equals(root.opt("ok"))) throw new Failure("设备拒绝登录，请检查密码。");
                Object candidate = result == null ? null : result.opt("token");
                if (candidate == null) {
                    for (String line : response.headers("Set-Cookie")) {
                        Cookie cookie = Cookie.parse(outbound.url(), line);
                        if (cookie != null && cookie.name().equals("auth_token") && cookie.matches(outbound.url())
                                && cookie.expiresAt() > System.currentTimeMillis()) {
                            candidate = cookie.value();
                            break;
                        }
                    }
                }
                if (!(candidate instanceof String) || !validToken((String) candidate)) throw invalid();
                if (relay != null) relay.absorb(response);
                synchronized (this) {
                    if (closed) throw new IOException();
                    token = (String) candidate;
                }
            }
            if (root.has("ok") && !Boolean.TRUE.equals(root.opt("ok"))) throw new Failure("设备拒绝了此次请求。");
            if ((body != null || api == Api.PRESS) && !login) {
                Object state = result != null && result.has("status") ? result.opt("status") : root.opt("status");
                boolean acknowledged = api == Api.SET_PRIVACY &&
                        Boolean.TRUE.equals((result == null ? root : result).opt("success"));
                if (state != null ? !"success".equals(state) : !acknowledged && !Boolean.TRUE.equals(root.opt("ok")))
                    throw new Failure("设备未确认操作，请刷新状态。");
            }
            return root.has("result") ? root.opt("result") : root;
        } catch (JSONException invalid) {
            throw invalid();
        }
    }

    String identity(){return relay==null?origin.host()+(origin.port()==443?"":":"+origin.port()):relay.host();}
    private String cookies(HttpUrl url,String session) {
        return relay==null?"auth_token="+session:relay.cookie(url,session);
    }

    final java.util.Map<String,Long> receipts = new java.util.concurrent.ConcurrentHashMap<>();
    private volatile okhttp3.Call transfer;

    void cancelTransfer(){okhttp3.Call call=transfer;if(call!=null)call.cancel();}

    void transfer(String name, RequestBody upload, java.io.OutputStream out, long expected,
                  java.util.function.LongConsumer progress)throws IOException {
        if(!MediaDrive.valid(name)||expected<0||Thread.currentThread().isInterrupted())throw invalid();
        String session=token;
        if(session==null||closed)throw expired();
        HttpUrl.Builder path=origin.newBuilder().addPathSegments((upload==null?Api.DOWNLOAD:Api.UPLOAD).path)
                .addQueryParameter("image",name);
        if(upload!=null)path.addQueryParameter("remove_incomplete","1");
        HttpUrl url=path.build();
        Request.Builder request=new Request.Builder().url(url).header("token",session)
                .header("Cookie",cookies(url,session)).header("Cache-Control","no-store");
        if(upload!=null)request.post(upload);
        okhttp3.Call call=http.newBuilder().callTimeout(1,TimeUnit.HOURS).writeTimeout(90,TimeUnit.SECONDS)
                .readTimeout(90,TimeUnit.SECONDS).build().newCall(request.build());
        transfer=call;
        try(Response response=call.execute()){
            if(response.code()==401||response.code()==403)throw expired();
            if(response.code()==507)throw new Failure("设备空间不足。");
            ResponseBody body=response.body();
            if(!response.isSuccessful()||body==null)throw invalid();
            if(upload!=null){
                if(body.source().request(MAX_RESPONSE+1L))throw invalid();
                JSONObject root=new JSONObject(body.string());
                if(!Boolean.TRUE.equals(root.opt("ok")))throw invalid();
                JSONObject result=root.optJSONObject("result");
                JSONObject image=result==null?null:result.optJSONObject("image");
                if(image!=null&&image.has("written")&&image.optLong("written",-1)!=expected)throw invalid();
            }else{
                String type=response.header("Content-Type","").toLowerCase(java.util.Locale.ROOT);
                if(response.code()!=200||type.contains("json")||type.contains("html")||
                        (body.contentLength()>=0 && body.contentLength()!=expected))throw invalid();
                MediaDrive.copy(body.byteStream(),out,expected,progress);
            }
        }catch(JSONException malformed){throw invalid();}
        finally{transfer=null;}
    }

    enum Channel {
        INPUT("api/ws"), VIDEO("api/media/ws"), JANUS("janus/ws");
        final String path;
        Channel(String path) { this.path = path; }
    }

    Request handshake(Channel channel) throws IOException {
        String session = token;
        if (closed || session == null) throw expired();
        HttpUrl url = origin.newBuilder().addPathSegments(channel.path)
                .addQueryParameter("auth_token", session).build();
        Request.Builder request = new Request.Builder().url(url)
                .header("token", session).header("Cookie", cookies(url,session));
        if (channel == Channel.JANUS) request.header("Sec-WebSocket-Protocol", "janus-protocol");
        return request.build();
    }

    okhttp3.WebSocket connect(Channel channel, okhttp3.WebSocketListener listener) throws IOException {
        return http.newWebSocket(handshake(channel), listener);
    }

    static boolean validToken(String token) {
        return token.length() <= 4096 && token.matches("[\\x21-\\x7e&&[^;,]]+");
    }
    private static Failure invalid() { return new Failure("设备响应格式异常，请检查固件或改用网页。"); }
    private static Failure expired() { return new Failure("设备会话已失效，请重新登录。", true); }

    @Override public synchronized void close() {
        closed = true;
        token = null;
        http.dispatcher().cancelAll();
        http.dispatcher().executorService().execute(http.connectionPool()::evictAll);
    }
}

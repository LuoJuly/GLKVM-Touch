package io.github.luojuly.glkvmtouch;

import static org.junit.Assert.*;
import static io.github.luojuly.glkvmtouch.DeviceClient.Api;
import static io.github.luojuly.glkvmtouch.DeviceClient.Failure;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.After;
import org.junit.Test;
import java.io.FileInputStream;
import java.io.IOException;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Protocol;
import okhttp3.Response;
import okhttp3.ResponseBody;
import okio.Buffer;

/** Every test terminates the request in the interceptor, before DNS or a socket. */
public class DeviceClientTest {
    private final List<String> sent = new ArrayList<>();
    private final ArrayDeque<String> replies = new ArrayDeque<>();
    private int code = 200;
    private String cookie;
    private final DeviceClient device = new DeviceClient(PageScope.local("kvm.local:8443"),
            new OkHttpClient.Builder().addInterceptor(chain -> {
                var request = chain.request();
                assertEquals("https", request.url().scheme());
                assertEquals("kvm.local", request.url().host());
                assertEquals(8443, request.url().port());
                boolean login = request.url().encodedPath().endsWith("/login");
                assertEquals(login ? null : "session", request.header("token"));
                assertEquals(login ? null : "auth_token=session", request.header("Cookie"));
                Buffer data = new Buffer();
                if (request.body() != null) request.body().writeTo(data);
                sent.add(request.method()+" "+request.url().encodedPath()+
                        (request.url().encodedQuery()==null ? "" : "?"+request.url().encodedQuery())+" "+data.readUtf8());
                assertFalse("unexpected request "+sent.size(),replies.isEmpty());
                var reply = new Response.Builder().request(request).protocol(Protocol.HTTP_1_1)
                        .code(code).message("fixture")
                        .body(ResponseBody.create(replies.remove(),MediaType.get("application/json")));
                if (cookie != null) reply.addHeader("Set-Cookie",cookie);
                return reply.build();
            }));

    private static final String OK = "{\"ok\":true}";
    private void login() throws IOException {
        replies.add("{\"ok\":true,\"result\":{\"token\":\"session\"}}");
        device.login("a +汉~*");
    }
    @After public void close() { device.close(); }

    @Test public void loginOnlyForCanonicalLocalOriginsAndNeverReuseAfterClosing() throws Exception {
        assertThrows(IllegalArgumentException.class, () -> new DeviceClient(PageScope.cloud()));
        assertThrows(IllegalArgumentException.class, () -> new DeviceClient(PageScope.practice()));
        assertThrows(Failure.class, () -> device.info(Api.HID));
        login();
        assertEquals("POST /api/auth/login user=admin&passwd=a%20%2B%E6%B1%89~%2A&expire=0",sent.get(0));
        replies.add("{\"ok\":true,\"result\":{\"model\":\"GL-RM1\"}}");
        assertEquals("GL-RM1",device.info(Api.MODEL).getString("model"));
        device.close();
        assertFalse(device.authenticated());
        assertThrows(IOException.class, () -> device.info(Api.HID));
        assertEquals(2,sent.size());
    }

    @Test public void onlyAcceptMatchingCookieAndNeverOverrideInvalidToken() throws Exception {
        for (String bad : new String[]{"Domain=outside.example","Path=/wrong","Max-Age=0"}) {
            cookie="auth_token=session; Secure; "+bad;
            replies.add(OK);
            assertThrows(Failure.class, () -> device.login("test"));
        }
        cookie="auth_token=session; Secure; HttpOnly; Path=/";
        for (String invalid : new String[]{"bad;other=1","bad,token","", "two words","x\\r\\n"}) {
            replies.add("{\"ok\":true,\"result\":{\"token\":\""+invalid+"\"}}");
            assertThrows(Failure.class, () -> device.login("test"));
        }
        replies.add(OK);
        device.login("test");
        assertTrue(device.authenticated());
        replies.add(OK);
        device.info(Api.HID);
    }

    @Test public void noLoginAfterRejectionHtmlRedirectOrSecondFactor() {
        for (int status : new int[]{301,401,403,429,503}) {
            code=status; replies.add(OK);
            assertThrows(Failure.class, () -> device.login("test"));
        }
        code=200;
        for (String invalid : new String[]{"<html>login</html>", "{}", "{\"ok\":true,\"two_step_required\":true}",
                "{\"ok\":true,\"result\":{\"two_step_required\":true,\"token\":\"session\"}}", "[]",
                "{\"ok\":true,\"x\":\""+"x".repeat(1024*1024)+"\"}"}) {
            replies.add(invalid);
            assertThrows(Failure.class, () -> device.login("test"));
        }
        assertFalse(device.authenticated());
    }

    @Test public void expiredSessionStopsFurtherApiCalls() throws Exception {
        login();
        code=401;
        replies.add(OK);
        assertTrue(assertThrows(Failure.class, () -> device.info(Api.HID)).expired);
        assertFalse(device.authenticated());
        assertThrows(Failure.class, () -> device.info(Api.ATX));
        assertEquals(2,sent.size());
    }

    @Test public void literalTypingNeverSendsReturnOrPartialUnicode() throws Exception {
        login();
        for (String value : new String[]{"", "a\n", "\rabc", "a\tb", "中文", "a".repeat(1025)})
            assertThrows(Failure.class, () -> device.type(value));
        assertEquals(1, sent.size());
        replies.add(OK);
        device.type("hello + %= @");
        assertEquals("POST /api/hid/print hello + %= @",sent.get(1));
    }

    private static List<Edid.Preset> catalog() throws IOException {
        var all = new LinkedHashMap<String,Edid.Preset>();
        Edid.local(all,new FileInputStream("build/generated/glkvm/assets/display-presets.tsv"));
        return new ArrayList<>(all.values());
    }

    @Test public void allIosProfilesPassAndChecksumErrorsAreRejected() throws Exception {
        var profiles=catalog();
        assertEquals(25,profiles.size());
        assertEquals("3840×2160",profiles.get(0).size);
        String value=profiles.get(0).code;
        assertEquals(value,Edid.normalize("\n "+value.toLowerCase()+"\t"));
        assertNull(Edid.normalize(value.substring(0,510)+"00"));
        assertNull(Edid.normalize(value.substring(0,256)));
        assertNull(Edid.normalize("00".repeat(128)));
        var comet=new Edid("", "GL-RMQ1",profiles);
        assertFalse(comet.allowed(profiles.get(0)));
        assertTrue(comet.allowed(profiles.get(3)));
        assertFalse(new Edid(value,"other",profiles).allowed(profiles.get(0)));
    }

    @Test public void deviceLabelsWinButSameDimensionsCanHaveDifferentTimings() throws Exception {
        var all=new LinkedHashMap<String,Edid.Preset>();
        var profiles=catalog();
        Edid.device(all,new JSONObject().put("edids", new JSONArray().put(
                new JSONObject().put("title","my display").put("data",profiles.get(3).code)).put("invalid")));
        Edid.device(all,new JSONObject().put("model B",profiles.get(4).code));
        Edid.device(all,new JSONArray().put(profiles.get(3).code));
        assertEquals(2,all.size());
        assertTrue(all.get(profiles.get(3).code).title.contains("my display"));
        assertEquals(profiles.get(3).size,profiles.get(4).size);
    }

    private static class Backup implements Edid.Backup {
        String code;
        public boolean save(String value) { code=value; return true; }
        public String previous() { return code; }
    }
    private static String edid(String value) { return "{\"result\":{\"edid\":\""+value+"\"}}"; }

    @Test public void checksBeforeWritingBacksUpAndReadsBack() throws Exception {
        login();
        var profiles=catalog();
        var state=new Edid(profiles.get(1).code,"",profiles);
        Backup backup=new Backup();
        replies.addAll(Arrays.asList(OK,edid(state.current),OK,edid(profiles.get(0).code)));
        state.apply(device,profiles.get(0),backup,false);
        assertEquals(state.current,backup.code);
        assertEquals("POST /api/upgrade/edid edid="+profiles.get(0).code,sent.get(3));
        assertEquals("GET /api/upgrade/get_edid ",sent.get(4));
    }

    @Test public void staleReadOrWrongBackupBlocksWriteAndRejectionPreservesRecovery() throws Exception {
        login();
        var profiles=catalog();
        var state=new Edid(profiles.get(1).code,"",profiles);
        Backup backup=new Backup();
        backup.code=profiles.get(2).code;
        replies.addAll(Arrays.asList(OK,edid(profiles.get(3).code),OK,edid(state.current)));
        assertThrows(Failure.class, () -> state.apply(device,profiles.get(0),backup,false));
        assertThrows(Failure.class, () -> state.apply(device,profiles.get(0),backup,true));
        assertTrue(sent.stream().noneMatch(s -> s.startsWith("POST /api/upgrade")));
        replies.addAll(Arrays.asList(OK,edid(state.current),"{\"ok\":false}",edid(state.current)));
        assertThrows(Failure.class, () -> state.apply(device,profiles.get(0),backup,false));
        assertEquals(profiles.get(2).code,backup.code);
        assertEquals(1,sent.stream().filter(s -> s.startsWith("POST /api/upgrade")).count());
    }

    @Test public void streamIsBoundedAndOnlyChangedSupportedValuesArePosted() throws Exception {
        login();
        String raw="{\"features\":{\"resolution\":true,\"h264\":false},"
                +"\"limits\":{\"available_resolutions\":[\"1280x720\",\"1920x1080\",\"bad\"],"
                +"\"desired_fps\":{\"min\":10,\"max\":60}},"
                +"\"params\":{\"resolution\":\"1280x720\",\"desired_fps\":30,\"h264_bitrate\":2000}}";
        var state = new DeviceSettings.Stream(new JSONObject(raw));
        assertNull(state.bitrate);
        assertThrows(Failure.class, () -> state.changes(Map.of("desired_fps","90")));
        assertThrows(Failure.class, () -> state.changes(Map.of("h264_bitrate","4000")));
        assertThrows(Failure.class, () -> state.changes(Map.of("resolution","bad")));
        replies.addAll(Arrays.asList(raw,OK,raw.replace(":30",":60")));
        state.apply(device,Map.of("desired_fps","60","resolution","1280x720"));
        assertEquals("POST /api/streamer/set_params?desired_fps=60 ",sent.get(2));
    }

    @Test public void mouseOutputIsCheckedAndConfirmed() throws Exception {
        login();
        String raw="{\"mouse\":{\"outputs\":{\"available\":[\"usb\",\"usb_rel\"],\"active\":\"usb\"}}}";
        var state=new DeviceSettings.Mouse(new JSONObject(raw));
        assertEquals("usb_rel",state.relative);
        replies.addAll(Arrays.asList(raw,raw,OK,raw.replace("active\":\"usb","active\":\"usb_rel")));
        assertThrows(Failure.class, () -> state.change(device,"other"));
        state.change(device,state.relative);
        assertEquals("POST /api/hid/set_params?mouse_output=usb_rel ",sent.get(3));
    }

    @Test public void tlsFailureDoesNotRetryOrPersistLogin() {
        var count = new java.util.concurrent.atomic.AtomicInteger();
        try (DeviceClient other = new DeviceClient(PageScope.local("kvm.local"),
                new OkHttpClient.Builder().addInterceptor(chain -> {
                    count.incrementAndGet();
                    throw new javax.net.ssl.SSLHandshakeException("fixture");
                }))) {
            assertThrows(javax.net.ssl.SSLHandshakeException.class, () -> other.login("test"));
            assertFalse(other.authenticated());
            assertEquals(1, count.get());
        }
    }

    @Test public void privacyAndPowerCheckCapabilitiesBeforeActing() throws Exception {
        login();
        assertEquals("00:11:22:33:AA:BB", DeviceSettings.mac("00-11-22-33-aa-bb"));
        assertThrows(Failure.class, () -> DeviceSettings.mac("bad mac"));
        replies.add("{\"enabled\":true,\"busy\":true}");
        assertThrows(Failure.class, () -> DeviceSettings.power(device,"reset"));
        assertThrows(Failure.class, () -> DeviceSettings.power(device,"unsupported"));
        assertEquals(2,sent.size());
        String visible="{\"success\":true,\"privacy_enable\":false}";
        String hidden="{\"success\":true,\"privacy_enable\":true}";
        replies.addAll(Arrays.asList(visible,hidden,hidden));
        DeviceSettings.setPrivacy(device,false);
        assertEquals("POST /api/system/set_param?privacy_enable=true ",sent.get(3));
        replies.addAll(Arrays.asList(hidden,"{\"result\":"+visible+"}",visible));
        DeviceSettings.setPrivacy(device,true);
        replies.addAll(Arrays.asList(visible,hidden,visible));
        assertThrows(Failure.class, () -> DeviceSettings.setPrivacy(device,false));
    }
}

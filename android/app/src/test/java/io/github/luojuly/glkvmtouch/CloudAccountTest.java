package io.github.luojuly.glkvmtouch;

import static org.junit.Assert.*;
import org.junit.Test;
import java.io.IOException;
import java.util.*;
import okhttp3.*;
import okio.Buffer;
import static io.github.luojuly.glkvmtouch.DeviceClient.Failure;

public class CloudAccountTest {
    private final Queue<String> replies=new ArrayDeque<>();
    private final List<Request> calls=new ArrayList<>();
    private OkHttpClient.Builder fake(){
        return new OkHttpClient.Builder().addInterceptor(chain->{
            calls.add(chain.request());
            String fixture=replies.remove();
            var response=new Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).message("test");
            int code=200;
            if(fixture.startsWith("->")){
                code=302;
                response.header("Location",fixture.substring(2)).addHeader("Set-Cookie","route=cloud; Path=/node/; Secure")
                        .addHeader("Set-Cookie","auth_token=wrong; Path=/; Secure");
                fixture="";
            } else if(fixture.equals("404"))code=404;
            if(chain.request().url().encodedPath().endsWith("/auth/login"))
                response.addHeader("Set-Cookie","route=refreshed; Path=/node/; Secure");
            return response.code(code).body(ResponseBody.create(fixture,MediaType.get("application/json"))).build();
        });
    }

    @Test public void pendingSecondFactorCannotListOrSendCleartext()throws Exception{
        try(CloudAccount cloud=new CloudAccount("test",fake())){
            replies.addAll(List.of("{\"code\":-2010,\"info\":\"challenge\"}","{\"code\":0,\"info\":{\"token\":\"verified\"}}",
                    "{\"code\":0,\"info\":{\"records\":[{\"mac\":\"aabbccddeeff\",\"deviceName\":\"desk\"}]}}",
                    "{\"code\":0,\"info\":{\"url\":\"https://bad.example/\"}}","{\"code\":10000002}"));
            assertFalse(cloud.login("user","sensitive123"));
            Buffer b=new Buffer();calls.get(0).body().writeTo(b);
            assertFalse(b.readUtf8().contains("sensitive123"));
            assertNotNull(calls.get(0).header("signature"));
            assertThrows(Failure.class,cloud::devices);
            assertThrows(Failure.class,()->cloud.otp("12ab45"));
            assertEquals(1,calls.size());
            cloud.otp("001234");
            var list=cloud.devices();
            assertEquals("verified",calls.get(2).header("token"));
            assertEquals("desk",list.get(0).name);
            assertThrows(Failure.class,()->cloud.relay(list.get(0)));
            assertTrue(assertThrows(Failure.class,cloud::devices).expired);
        }
    }

    @Test public void onlySendDeviceCredentialsToProbedRoute()throws Exception{
        replies.addAll(List.of("->/node/index.html","landing","{\"ok\":true,\"result\":{\"is_inited\":true}}",
                "{\"ok\":true,\"result\":{\"token\":\"device/+\"}}"));
        try(DeviceClient device=relay()){
            device.login("pass");
            assertEquals(4,calls.size());
            for(int i=0;i<3;i++)assertEquals("GET",calls.get(i).method());
            Request login=calls.get(3);
            assertEquals("https://relay.glkvm.cn/node/api/auth/login",login.url().toString());
            assertEquals("route=cloud",login.header("Cookie"));
            for(var channel:DeviceClient.Channel.values()){
                Request ws=device.handshake(channel);
                assertEquals("route=refreshed; auth_token=device/+",ws.header("Cookie"));
                assertEquals("device/+",ws.url().queryParameter("auth_token"));
                assertEquals("/node/"+channel.path,ws.url().encodedPath());
                assertEquals(channel==DeviceClient.Channel.JANUS?"janus-protocol":null,ws.header("Sec-WebSocket-Protocol"));
            }
        }
    }

    @Test public void redirectsAndFalseGatewaysCannotReceivePasswords()throws Exception{
        for(String location:List.of("https://other.glkvm.cn/","http://relay.glkvm.cn/","//bad.example/")){
            replies.add("->"+location);
            try(DeviceClient device=relay()){assertThrows(IOException.class,()->device.login("pass"));}
        }
        replies.addAll(List.of("landing","404","{}"));
        try(DeviceClient device=relay()){assertThrows(IOException.class,()->device.login("pass"));}
        assertTrue(calls.stream().allMatch(r->r.method().equals("GET")&&r.url().host().equals("relay.glkvm.cn")));
    }
    private DeviceClient relay()throws IOException{
        return new DeviceClient(PageScope.cloud(),new CloudRelay("https://relay.glkvm.cn/connect?t=one"),"ab",fake());
    }
}

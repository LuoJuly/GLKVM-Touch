package io.github.luojuly.glkvmtouch;

import java.time.LocalDateTime;

/** Only fixed events can be persisted. Never accept URLs, exceptions or user input. */
final class DiagnosticLog {
    static final int LIMIT=300;
    enum Event {
        OPEN("打开应用"), RESUME("返回前台"), PAUSE("进入后台"), LOGIN("已登录设备"),
        CLOUD("已登录国内云"), ERROR("设备请求失败"), TLS("证书验证失败"), APPLY("设备已确认设置"),
        DESKTOP("打开远程桌面"), EXIT("离开远程桌面"), WEB("网页连接"),
        START("开始串流"), DIRECT("原生 H.264 首帧"), RTC("原生 WebRTC 首帧"),
        RECOVER("切换兼容解码"), RETRY("串流中断，准备重连"), FAILED("串流失败"),
        SNAPSHOT("请求截图"), RECORD("录制远程画面"), AUTO("开启自动码率"), CLEAR("清除登录数据");
        final String label;
        Event(String label){this.label=label;}
    }
    static String append(String prior, Event event, LocalDateTime now){
        String next=prior+now.withNano(0).toString().replace('T',' ')+"   "+event.label+"\n";
        int lines=0;
        for(int i=next.length()-1;i>=0;i--)if(next.charAt(i)=='\n'&&++lines>LIMIT)return next.substring(i+1);
        return next;
    }
}

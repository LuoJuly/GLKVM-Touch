package io.github.luojuly.glkvmtouch;

import android.content.res.AssetManager;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/** The shared controls run entirely in JavaScript. No app object is exposed to a page. */
final class ConsoleAssets {
    final byte[] practice;
    final String back;
    final String frame;
    private final String bridge;
    private final String controls;

    ConsoleAssets(AssetManager assets) throws IOException {
        practice = read(assets, "practice.html");
        back = new String(read(assets, "console-back.js"), StandardCharsets.UTF_8);
        frame = new String(read(assets, "console-frame.js"), StandardCharsets.UTF_8);
        bridge = new String(read(assets, "bridge.js"), StandardCharsets.UTF_8);
        controls = new String(read(assets, "console.js"), StandardCharsets.UTF_8);
    }

    private static byte[] read(AssetManager assets, String name) throws IOException {
        try (InputStream input = assets.open(name); ByteArrayOutputStream bytes = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            for (int n; (n = input.read(buffer)) != -1;) bytes.write(buffer, 0, n);
            return bytes.toByteArray();
        }
    }

    static String adapt(String source, boolean practice) {
        String code = source.replace("window.webkit.messageHandlers.touchSurface", "({postMessage:receive,surface:receive.surface})")
                .replace("false /* allowLocal */", "true")
                .replace("false /* allowHID */", "true");
        if (practice) {
            code = code.replace("const local = location.protocol === 'file:' && location.pathname.endsWith('/practice.html');",
                    "const local = true;");
        }
        return code;
    }

    String desktop(AssetManager assets) throws IOException {
        String source = new String(read(assets, "desktop.js"), StandardCharsets.UTF_8);
        return "(function(){\n"+source+"\n("+controls+
                ")(location.href,false,function(receive,WebSocket,KeyboardEvent){\n"+
                adapt(bridge,false)+"\n},controlsAPI);return true;})()";
    }

    String script(PageScope scope, String url) {
        if (!scope.allows(url)) throw new IllegalArgumentException("Not the selected session");
        boolean localPractice = scope.mode == PageScope.Mode.PRACTICE;
        String approved = JSONObject.quote(url).replace("\u2028", "\\u2028").replace("\u2029", "\\u2029");
        return "(function(){if(window!==top || location.href!==" + approved +
                " || document.readyState!=='complete')return false;\n(" + controls + "\n)(" +
                approved + "," + localPractice + ",function(receive,WebSocket,KeyboardEvent){\n" +
                adapt(bridge, localPractice) + "\n});return true;})()";
    }
}

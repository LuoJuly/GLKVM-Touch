package io.github.luojuly.glkvmtouch;

import android.app.Dialog;
import android.app.KeyguardManager;
import android.content.Intent;
import android.content.SharedPreferences;
import android.view.Gravity;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.Toast;
import static android.view.ViewGroup.LayoutParams.MATCH_PARENT;

/** Require a fresh system credential on each foreground entry. Never receive the credential itself. */
final class PrivacyGate {
    private final MainActivity host;
    private final SharedPreferences prefs;
    private Dialog cover;
    private boolean checking,retry;

    PrivacyGate(MainActivity host){
        this.host=host;
        prefs=host.getSharedPreferences("privacy",0);
        if(enabled())lock();
    }
    boolean enabled(){return prefs.getBoolean("lock",false);}
    boolean locked(){return cover!=null;}
    void change(){authenticate(97);}
    void lock(){
        if(!enabled()||locked()||host.isFinishing()||host.isDestroyed())return;
        cover=new Dialog(host,android.R.style.Theme_Material_NoActionBar_Fullscreen);
        cover.setCancelable(false);
        cover.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        Button button=host.button("GLKVM Touch 已锁定\n轻点验证身份",host.ink,host.paper,()->authenticate(96));
        button.setGravity(Gravity.CENTER);
        cover.setContentView(button,new android.view.ViewGroup.LayoutParams(MATCH_PARENT,MATCH_PARENT));
        cover.show();
    }
    void resume(){if(locked()&&!checking&&!retry)authenticate(96);}
    private void authenticate(int code){
        if(checking)return;
        KeyguardManager keyguard=host.getSystemService(KeyguardManager.class);
        Intent intent=keyguard.createConfirmDeviceCredentialIntent("GLKVM Touch",
                code==97?(enabled()?"关闭应用锁":"开启应用锁"):"解锁远程控制台");
        if(intent!=null){
            try{checking=true;host.startActivityForResult(intent,code);return;}
            catch(android.content.ActivityNotFoundException|SecurityException e){checking=false;}
        }
        Toast.makeText(host,"请先在系统设置中配置锁屏密码",Toast.LENGTH_LONG).show();
    }
    void result(boolean changed,boolean ok){
        checking=false;
        retry=!ok;
        if(!ok)return;
        if(changed){
            boolean enable=!enabled();
            prefs.edit().putBoolean("lock",enable).apply();
            Toast.makeText(host,enable?"已开启应用锁":"已关闭应用锁",Toast.LENGTH_SHORT).show();
        }
        if(cover!=null){cover.dismiss();cover=null;}
    }
    void close(){if(cover!=null)cover.dismiss();}
}

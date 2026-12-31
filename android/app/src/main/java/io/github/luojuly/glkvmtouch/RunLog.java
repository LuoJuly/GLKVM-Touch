package io.github.luojuly.glkvmtouch;

import android.app.AlertDialog;
import android.content.*;
import android.widget.*;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.time.LocalDateTime;

final class RunLog {
    private final MainActivity host;
    private final SharedPreferences data;
    private String pending;
    RunLog(MainActivity host){
        this.host=host;
        data=host.getSharedPreferences("diagnostics",0);
    }
    void record(DiagnosticLog.Event event){
        if(data.getBoolean("enabled",false))data.edit().putString("entries",
                DiagnosticLog.append(data.getString("entries",""),event,LocalDateTime.now())).apply();
    }
    void show(){
        Dashboard sheet=new Dashboard(host,"运行日志");
        sheet.note("仅在本机保存最近 300 条事件，不记录地址、账号、按键或画面。");
        CheckBox enabled=new CheckBox(host);
        enabled.setText("记录运行日志");
        enabled.setTextColor(host.ink);
        enabled.setMinHeight(host.dp(48));
        enabled.setChecked(data.getBoolean("enabled",false));
        enabled.setOnCheckedChangeListener((b,on)->data.edit().putBoolean("enabled",on).apply());
        sheet.add(enabled);
        sheet.action("导出日志",()->{
            pending=data.getString("entries","");
            if(pending.isEmpty()){pending=null;notice("暂无可导出的日志");return;}
            try{host.startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE).setType("text/plain")
                    .putExtra(Intent.EXTRA_TITLE,"GLKVM-log.txt"),98);}
            catch(ActivityNotFoundException|SecurityException e){pending=null;notice("无法打开文件选择器");}
        });
        sheet.action("清空日志",()->new AlertDialog.Builder(host).setTitle("清空本机日志？")
                .setNegativeButton("取消",(d,i)->show()).setPositiveButton("清空",(d,i)->{
                    data.edit().remove("entries").apply();show();
                }).show());
        sheet.note(data.getString("entries","暂无日志"));
        sheet.show();
    }
    private void notice(String text){Toast.makeText(host,text,Toast.LENGTH_SHORT).show();}
    void finish(android.net.Uri uri){
        String text=pending;pending=null;
        if(text==null||uri==null||!"content".equals(uri.getScheme()))return;
        new Thread(()->{
            try(OutputStream output=host.getContentResolver().openOutputStream(uri,"wt")){
                if(output==null)throw new java.io.IOException();
                output.write(text.getBytes(StandardCharsets.UTF_8));
            }catch(java.io.IOException|RuntimeException e){host.runOnUiThread(()->notice("日志导出失败"));return;}
            host.runOnUiThread(()->notice("日志已导出"));
        },"Log export").start();
    }
}

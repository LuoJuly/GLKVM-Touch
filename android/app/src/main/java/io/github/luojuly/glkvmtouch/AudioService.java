package io.github.luojuly.glkvmtouch;

import android.app.*;
import android.content.Intent;
import android.os.IBinder;

/** Only started explicitly from the visible desktop. The process never restores sessions by itself. */
public final class AudioService extends Service {
    @Override public IBinder onBind(Intent intent){return null;}
    @Override public int onStartCommand(Intent intent,int flags,int id){
        String channel="desktop-audio";
        getSystemService(NotificationManager.class).createNotificationChannel(
                new NotificationChannel(channel,"后台收听",NotificationManager.IMPORTANCE_LOW));
        Intent open=new Intent(this,MainActivity.class).setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP|Intent.FLAG_ACTIVITY_CLEAR_TOP);
        startForeground(17,new Notification.Builder(this,channel).setSmallIcon(R.drawable.launcher_mono)
                .setContentTitle("GLKVM Touch · 后台收听").setContentText("轻点返回远程桌面关闭收听")
                .setContentIntent(PendingIntent.getActivity(this,0,open,PendingIntent.FLAG_IMMUTABLE))
                .setCategory(Notification.CATEGORY_TRANSPORT).setOngoing(true).build());
        return START_NOT_STICKY;
    }
    @Override public void onTaskRemoved(Intent root){stopSelf();}
}

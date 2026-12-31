package io.github.luojuly.glkvmtouch;

import org.json.JSONObject;
import java.io.*;
import java.util.Locale;
import java.util.function.LongConsumer;
import okhttp3.MediaType;
import okhttp3.RequestBody;
import okio.BufferedSink;
import static io.github.luojuly.glkvmtouch.DeviceClient.*;

final class MediaDrive {
    final JSONObject drive,images;
    final boolean attached,idle;
    final String selected;

    MediaDrive(JSONObject state)throws Failure{
        JSONObject storage=state.optJSONObject("storage");
        drive=state.optJSONObject("drive");
        images=storage==null?null:storage.optJSONObject("images");
        if(drive==null||images==null||!Boolean.TRUE.equals(state.opt("enabled"))
                ||Boolean.FALSE.equals(state.opt("online"))||!(drive.opt("connected") instanceof Boolean))
            throw new Failure("设备未提供可用的虚拟存储。");
        attached=drive.optBoolean("connected");
        idle=!attached&&!state.optBoolean("busy");
        JSONObject current=drive.optJSONObject("image");
        selected=current==null?"":current.optString("name","");
    }
    static boolean valid(String name){
        if(name==null||name.getBytes(java.nio.charset.StandardCharsets.UTF_8).length>255)return false;
        for(String part:name.split("/",-1))if(part.isEmpty()||part.equals(".")||part.equals("..")||
                part.matches("(?s).*[\\\\\\p{C}].*"))return false;
        return true;
    }
    static MediaDrive read(DeviceClient c)throws IOException{return new MediaDrive(c.info(Api.DISK));}
    private static Failure changed(){return new Failure("介质忙或已发生变化，请刷新后再试。");}
    long length(String name)throws Failure{
        JSONObject file=images.optJSONObject(name);
        if(!valid(name)||file==null||!file.optBoolean("complete")||file.optLong("size",-1)<0)throw changed();
        return file.optLong("size");
    }
    private boolean matches(String name,boolean iso,boolean rw,boolean connected){
        return selected.equals(name)&&attached==connected&&Boolean.valueOf(iso).equals(drive.opt("cdrom"))
                &&Boolean.valueOf(rw).equals(drive.opt("rw"));
    }
    static void mount(DeviceClient c,String name,boolean rw)throws IOException{
        MediaDrive before=read(c);
        boolean iso=name.toLowerCase(Locale.ROOT).endsWith(".iso");
        if(!before.idle||before.length(name)<=0)throw changed();
        if(rw){
            TransferDisk.serial(name);
            if(!Long.valueOf(TransferDisk.SIZE).equals(c.receipts.get(name))||before.length(name)!=TransferDisk.SIZE)throw changed();
        }
        c.call(Api.SELECT,"image",name,"cdrom",iso?"1":"0","rw",rw?"1":"0");
        MediaDrive check=read(c);
        if(!check.idle||!check.matches(name,iso,rw,false)||before.length(name)!=check.length(name))throw changed();
        c.call(Api.ATTACH,"connected","1");
        for(int delay:new int[]{250,600,900}){
            try{Thread.sleep(delay);}catch(InterruptedException e){Thread.currentThread().interrupt();throw new IOException();}
            if(read(c).matches(name,iso,rw,true))return;
        }
        throw changed();
    }

    static void eject(DeviceClient c,String name)throws IOException{
        MediaDrive state=read(c);
        if(!valid(name)||!state.attached||!name.equals(state.selected))throw changed();
        c.call(Api.ATTACH,"connected","0");
        if(read(c).attached)throw changed();
    }
    void remove(DeviceClient c,String name)throws IOException{
        long size=length(name);
        Object stamp=images.optJSONObject(name).opt("mod_ts");
        if(!idle||!(stamp instanceof Number)||!Long.valueOf(size).equals(c.receipts.get(name)))throw changed();
        MediaDrive current=read(c);
        if(!current.idle||size!=current.length(name)||!stamp.equals(current.images.optJSONObject(name).opt("mod_ts")))throw changed();
        if(!current.selected.equals(name)){
            c.call(Api.SELECT,"image",name,"cdrom",name.endsWith(".iso")?"1":"0","rw","0");
            current=read(c);
        }
        JSONObject file=current.drive.optJSONObject("image");
        if(!current.idle||!current.selected.equals(name)||file==null||!file.optBoolean("removable")||
                !file.optBoolean("in_storage")||size!=current.length(name)||!stamp.equals(current.images.optJSONObject(name).opt("mod_ts")))throw changed();
        c.call(Api.REMOVE,"image",name);
        if(read(c).images.has(name))throw changed();
        c.receipts.remove(name);
    }

    static void copy(InputStream in,OutputStream out,long expected,LongConsumer progress)throws IOException{
        byte[] buffer=new byte[65536];
        long total=0;
        for(int n;(n=in.read(buffer))!=-1;){
            if(Thread.currentThread().isInterrupted()||n>expected-total)throw changed();
            out.write(buffer,0,n);total+=n;progress.accept(total);
        }
        if(total!=expected)throw changed();
    }

    static void upload(DeviceClient c,String name,InputStream stream,long size,boolean temporary,LongConsumer progress)throws IOException{
        MediaDrive state=read(c);
        if(!state.idle||state.images.has(name)||!valid(name)||size<=0)throw changed();
        RequestBody body=new RequestBody(){
            @Override public boolean isOneShot(){return true;}
            @Override public long contentLength(){return size;}
            @Override public MediaType contentType(){return MediaType.get("application/octet-stream");}
            @Override public void writeTo(BufferedSink sink)throws IOException{
                copy(stream,sink.outputStream(),size,progress);
            }
        };
        c.transfer(name,body,null,size,progress);
        if(read(c).length(name)!=size)throw changed();
        if(temporary){
            c.receipts.put(name,size);
            mount(c,name,name.endsWith(".img"));
        }
    }
}

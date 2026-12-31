package io.github.luojuly.glkvmtouch;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.*;
import static java.nio.charset.StandardCharsets.*;
import static io.github.luojuly.glkvmtouch.DeviceClient.Failure;

/** Data-only images compatible with ExchangeDisk and ClipboardDisc on iOS. */
final class TransferDisk {
    static final int SIZE=16*1024*1024, LIMIT=15*1024*1024;
    private static final int FAT=32768, ROOT=512+2*FAT, DATA=ROOT+512*32, CLUSTERS=2+(SIZE-DATA)/1024;
    private static final int[] UNITS={1,3,5,7,9,14,16,18,20,22,24,28,30};
    private static Failure invalid(){return new Failure("临时 U 盘格式或文件名已改变，请保存完整镜像。");}
    static int serial(String image)throws Failure{
        if(!image.matches("Touch-[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\\.img"))throw invalid();
        return Integer.parseUnsignedInt(image.substring(6,14),16);
    }
    static boolean valid(String name){
        return name!=null&&!name.isEmpty()&&name.getBytes(UTF_8).length<=255&&UTF_8.newEncoder().canEncode(name)
                &&!name.startsWith(".")&&!name.endsWith(".")&&!name.endsWith(" ")
                &&!name.matches("(?i)(CON|PRN|NUL|AUX|COM[1-9]|LPT[1-9])(\\..*)?")
                &&!name.matches("(?s).*[\\\\/:*?\"<>|\\p{C}&&[^\\p{So}]].*");
    }

    private static int sum(byte[] a,int entry){
        int value=0;
        for(int i=0;i<11;i++)value=(((value>>1)|(value<<7))+a[entry+i])&255;
        return value;
    }

    private static void ascii(byte[] a,int offset,String s){
        System.arraycopy(s.getBytes(US_ASCII),0,a,offset,s.length());
    }

    static byte[] usb(int serial,String name,byte[] input)throws Failure{
        if(input!=null&&(!valid(name)||input.length>LIMIT))throw new Failure("文件名不符合 Windows 规则或文件超过 15 MiB。");
        byte[] a=new byte[SIZE];
        ByteBuffer b=ByteBuffer.wrap(a).order(ByteOrder.LITTLE_ENDIAN);
        a[0]=(byte)235;a[1]=60;a[2]=(byte)144;
        ascii(a,3,"MSDOS5.0");
        b.putShort(11,(short)512);a[13]=2;a[14]=1;a[16]=2;b.putShort(17,(short)512);
        b.putShort(19,(short)(SIZE/512));a[21]=(byte)248;a[22]=64;a[24]=32;a[26]=64;a[36]=(byte)128;a[38]=41;
        b.putInt(39,serial);ascii(a,43,"GLKVM TOUCHFAT16   ");
        a[62]=(byte)235;a[63]=(byte)254;b.putShort(510,(short)0xaa55);b.putInt(512,0xfffffff8);
        ascii(a,ROOT,"GLKVM TOUCH");a[ROOT+11]=8;
        if(input!=null){
            int count=(name.length()+12)/13,entry=ROOT+32*(1+count);
            int dot=name.lastIndexOf('.');
            String ext=dot<0?"BIN":name.substring(dot+1).toUpperCase(Locale.ROOT);
            ascii(a,entry,"TRANSFER"+(ext.matches("[A-Z0-9]{1,3}")?(ext+"  ").substring(0,3):"BIN"));
            for(int n=1;n<=count;n++){
                int p=entry-32*n;
                a[p]=(byte)(n|(n==count?64:0));a[p+11]=15;a[p+13]=(byte)sum(a,entry);
                for(int j=0;j<13;j++){
                    int k=(n-1)*13+j;
                    b.putShort(p+UNITS[j],(short)(k<name.length()?name.charAt(k):k==name.length()?0:65535));
                }
            }
            LocalDate date=LocalDate.now();
            for(int field:new int[]{16,18,24})b.putShort(entry+field,(short)(((date.getYear()-1980)<<9)|(date.getMonthValue()<<5)|date.getDayOfMonth()));
            a[entry+11]=32;a[entry+26]=(byte)(input.length==0?0:2);
            b.putInt(entry+28,input.length);
            for(int i=0;i<input.length;i+=1024)b.putShort(516+(i/1024)*2,(short)(i+1024>=input.length?65535:3+i/1024));
            System.arraycopy(input,0,a,DATA,input.length);
        }
        System.arraycopy(a,512,a,512+FAT,FAT);
        return a;
    }

    static Map<String,byte[]> read(byte[] a,int serial)throws Failure{
        if(a.length!=SIZE)throw invalid();
        ByteBuffer b=ByteBuffer.wrap(a).order(ByteOrder.LITTLE_ENDIAN);
        if(b.getShort(510)!=(short)0xaa55||b.getShort(11)!=512||a[13]!=2||b.getShort(14)!=1||a[16]!=2||
                b.getShort(17)!=512||b.getShort(19)!=(short)(SIZE/512)||b.getShort(22)!=64||b.getInt(39)!=serial)throw invalid();
        for(int i=0;i<FAT;i++)if(a[512+i]!=a[512+FAT+i])throw invalid();
        Map<String,byte[]> files=new LinkedHashMap<>();
        Set<String> seen=new HashSet<>();
        BitSet used=new BitSet(CLUSTERS);
        int count=0;
        for(int p=ROOT;p<DATA&&a[p]!=0;p+=32){
            if(a[p]==(byte)229){count=0;continue;}
            if(a[p+11]==15){if(++count>20)throw invalid();continue;}
            int entries=count;count=0;
            if((a[p+11]&30)!=0)continue;
            String name;
            if(entries>0){
                StringBuilder units=new StringBuilder();
                for(int i=1;i<=entries;i++){
                    int pos=p-32*i;
                    if(a[pos]!=(i|(i==entries?64:0))||(a[pos+13]&255)!=sum(a,p))throw invalid();
                    for(int k:UNITS)units.append(b.getChar(pos+k));
                }
                int zero=units.indexOf("\0");
                name=zero<0?units.toString():units.substring(0,zero);
            }else{
                for(int k=0;k<11;k++)if(a[p+k]<32)throw invalid();
                name=new String(a,p,8,US_ASCII).trim();
                String ext=new String(a,p+8,3,US_ASCII).trim();
                if((a[p+12]&8)!=0)name=name.toLowerCase(Locale.ROOT);
                if(!ext.isEmpty())name+="."+((a[p+12]&16)!=0?ext.toLowerCase(Locale.ROOT):ext);
            }
            if(name.startsWith(".")&&!name.contains("/")&&!name.contains("\\"))continue;
            if(!valid(name)||!seen.add(name.toLowerCase(Locale.ROOT)))throw invalid();
            int length=b.getInt(p+28),cluster=b.getShort(p+26)&65535;
            if(length<0||length>SIZE-DATA||(length==0&&cluster!=0))throw invalid();
            byte[] output=new byte[length];
            for(int n=0;n<length;n+=1024){
                if(cluster<2||cluster>=CLUSTERS||used.get(cluster))throw invalid();
                used.set(cluster);
                System.arraycopy(a,DATA+(cluster-2)*1024,output,n,Math.min(1024,length-n));
                cluster=b.getShort(512+cluster*2)&65535;
            }
            if(length>0&&cluster<65528)throw invalid();
            files.put(name,output);
        }
        return files;
    }

    private static void both(byte[] a,int offset,int value,int n){
        for(int i=0;i<n;i++)a[offset+i]=a[offset+2*n-i-1]=(byte)(value>>>(i*8));
    }

    static byte[] iso(String name,byte[] data)throws Failure{
        if(!("TEXT.TXT".equals(name)||"IMAGE.PNG".equals(name))||data.length==0||data.length>SIZE)
            throw new Failure("请提供不超过 16 MiB 的文本或 PNG。");
        int sector=2048,p=16*sector,sectors=Math.max(300,21+(data.length+2047)/sector);
        byte[] a=new byte[sectors*sector];
        for(int i:new int[]{p,p+sector}){
            a[i]=(byte)(i==p?1:255);ascii(a,i+1,"CD001");a[i+6]=1;
        }
        Arrays.fill(a,p+8,p+72,(byte)32);Arrays.fill(a,p+190,p+813,(byte)32);
        ascii(a,p+40,"GLKVM_CLIP");ascii(a,p+574,"GLKVM TOUCH");
        both(a,p+80,sectors,4);both(a,p+120,1,2);both(a,p+124,1,2);
        both(a,p+128,sector,2);both(a,p+132,10,4);a[p+140]=18;a[p+151]=19;
        LocalDateTime now=LocalDateTime.now(ZoneOffset.UTC);
        String stamp=now.format(DateTimeFormatter.ofPattern("yyyyMMddHHmmssSS",Locale.ROOT));
        for(int k:new int[]{813,830})ascii(a,p+k,stamp);
        for(int k:new int[]{847,864})ascii(a,p+k,"0000000000000000");
        a[p+881]=1;
        for(int block:new int[]{18,19}){
            int i=block*sector;
            a[i]=1;a[i+(block==18?2:5)]=20;a[i+(block==18?6:7)]=1;
        }
        for(int i:new int[]{p+156,20*sector,20*sector+34,20*sector+68}){
            boolean file=i==20*sector+68;
            String id=file?name+";1":i==20*sector+34?"\1":"\0";
            a[i]=(byte)(33+id.length()+1-id.length()%2);
            both(a,i+2,file?21:20,4);both(a,i+10,file?data.length:sector,4);
            a[i+18]=(byte)(now.getYear()-1900);a[i+19]=(byte)now.getMonthValue();a[i+20]=(byte)now.getDayOfMonth();
            a[i+21]=(byte)now.getHour();a[i+22]=(byte)now.getMinute();a[i+23]=(byte)now.getSecond();
            a[i+25]=(byte)(file?0:2);both(a,i+28,1,2);a[i+32]=(byte)id.length();ascii(a,i+33,id);
        }
        System.arraycopy(data,0,a,21*sector,data.length);
        return a;
    }
}

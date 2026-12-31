package io.github.luojuly.glkvmtouch;

/** Parse H.264 SPS dimensions before configuring MediaCodec. Reject truncated or excessive sizes. */
final class AnnexB {
    int width,height;
    boolean key;
    private final byte[] bits=new byte[2048];
    private int pos,end;
    void read(byte[] packet){
        key=packet.length>1&&packet[1]!=0;
        for(int i=2;i+3<packet.length;i++){
            if(packet[i]!=0||packet[i+1]!=0||packet[i+2]!=1)continue;
            int type=packet[i+3]&31;
            if(type==5)key=true;
            if(type==5||type==1)return;
            if(type==7)parse(packet,i+4);
        }
    }
    private int take(int n){
        if(pos+n>end)throw new IllegalArgumentException();
        int value=0;
        for(int i=0;i<n;i++,pos++)value=value*2+((bits[pos/8]>>(7-pos%8))&1);
        return value;
    }
    private int ue(){
        int zeros=0;
        while(take(1)==0)if(++zeros>24)throw new IllegalArgumentException();
        return (1<<zeros)-1+take(zeros);
    }
    private int signed(){int n=ue();return (n&1)!=0?(n+1)/2:-n/2;}
    private void parse(byte[] data,int offset){
        pos=end=0;
        for(int i=offset;i<data.length&&end<bits.length*8;i++){
            if(i>=offset+2&&data[i-2]==0&&data[i-1]==0){
                if(data[i]==3)continue;
                if(data[i]==1)break;
            }
            bits[end/8]=data[i];end+=8;
        }
        int profile=take(8);take(16);ue();
        int chroma=1;
        if(profile!=66&&profile!=77&&profile!=88){
            chroma=ue();
            if(chroma>3)throw new IllegalArgumentException();
            if(chroma==3)take(1);
            ue();ue();take(1);
            if(take(1)!=0)for(int i=0;i<(chroma==3?12:8);i++)if(take(1)!=0){
                int scale=8;
                for(int j=0;j<(i<6?16:64)&&scale!=0;j++)scale=(scale+signed())&255;
            }
        }
        ue();int order=ue();
        if(order==0)ue();
        if(order==1){take(1);signed();signed();int n=ue();for(int i=0;i<n;i++)signed();}
        ue();take(1);
        int w=(ue()+1)*16,h=(ue()+1)*16,block=2-take(1);
        h*=block;
        if(block==2)take(1);
        take(1);
        if(take(1)!=0){
            w-=(ue()+ue())*(chroma==1||chroma==2?2:1);
            h-=(ue()+ue())*block*(chroma==1?2:1);
        }
        if(w<16||h<16||w>8192||h>8192||w*h>16777216)throw new IllegalArgumentException();
        width=w;height=h;
    }
}

package io.github.luojuly.glkvmtouch;

import org.webrtc.*;
import java.nio.ByteBuffer;

/** Single decoder thread. The WebRTC SDK wraps Android MediaCodec and yields shared EGL frames. */
final class DirectDecoder {
    private final AnnexB parser=new AnnexB();
    private final EglBase.Context context;
    private final VideoSink sink;
    private VideoDecoder decoder;
    DirectDecoder(EglBase.Context context,VideoSink sink){this.context=context;this.sink=sink;}
    void decode(byte[] packet){
        parser.read(packet);
        if(parser.width==0||packet.length<=2)return;
        if(decoder==null){
            if(!parser.key)return;
            HardwareVideoDecoderFactory factory=new HardwareVideoDecoderFactory(context);
            for(VideoCodecInfo codec:factory.getSupportedCodecs()){
                if("H264".equalsIgnoreCase(codec.name)){decoder=factory.createDecoder(codec);break;}
            }
            if(decoder==null||decoder.initDecode(new VideoDecoder.Settings(2,parser.width,parser.height),
                    (frame,time,qp)->sink.onFrame(frame))!=VideoCodecStatus.OK)throw new IllegalStateException();
        }
        EncodedImage image=EncodedImage.builder().setBuffer(ByteBuffer.wrap(packet,2,packet.length-2).slice(),null)
                .setEncodedWidth(parser.width).setEncodedHeight(parser.height)
                .setCaptureTimeNs(System.nanoTime()).setRotation(0)
                .setFrameType(parser.key?EncodedImage.FrameType.VideoFrameKey:EncodedImage.FrameType.VideoFrameDelta)
                .createEncodedImage();
        try{
            VideoCodecStatus status=decoder.decode(image,new VideoDecoder.DecodeInfo(false,0));
            if(status!=VideoCodecStatus.OK&&status!=VideoCodecStatus.NO_OUTPUT)throw new IllegalStateException();
        }finally{image.release();}
    }
    void close(){if(decoder!=null)decoder.release();}
}

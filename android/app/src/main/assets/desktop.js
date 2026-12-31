'use strict';
// This document is packaged with the app. Only the Android process sees routing cookies and tokens.
const screen = document.querySelector('#desktop'), ctx = screen.getContext('2d',{alpha:true});
const player = document.createElement('video');
player.playsInline = true;
player.autoplay = true;
const send = message => port.postMessage(JSON.stringify(message));
const controlsAPI={
  tools:()=>send({tools:true}),
  trends:()=>send({trends:true}),
  status:()=>send({deviceStatus:true}),
  save:options=>send({options}),
  haptic:haptic=>send({haptic}),
  type:()=>send({typeText:true})
};
let port, sequence=0, session, config, width=0, height=0, turns=0, scaleMode=0, reconnect=0;
const pending = new Map();
controlsAPI.position=()=>{
  if(!controlsAPI.video||!session?.native||screen.hidden)return;
  const r=screen.getBoundingClientRect();
  if(!(r.width&&r.height&&innerWidth&&innerHeight))return;
  const value={position:true,nativeId:session.socket.id,turns,x:r.x/innerWidth,y:r.y/innerHeight,
    w:r.width/innerWidth,h:r.height/innerHeight};
  const key=JSON.stringify(value);
  if(key!==session.position){session.position=key;send(value);}
};
controlsAPI.loupe=(x,y)=>send({nativeId:session.socket.id,loupe:true,x,y});
class Tunnel extends EventTarget {
  static get CONNECTING(){return 0;}
  constructor(name) {
    super();
    this.name = name==='VIDEO'||name==='JANUS'?name:'INPUT';
    this.id=++sequence;
    this.readyState=0;
    pending.set(this.id,this);
    send({open:this.name,id:this.id});
  }
  notify(type,data) {
    if (this.readyState===3) return;
    if(type==='open') this.readyState=1;
    if(type==='close'){this.readyState=3;pending.delete(this.id);}
    const event=type==='message'?new MessageEvent(type,{data}):new Event(type);
    this.dispatchEvent(event);
    this['on'+type]?.(event);
  }
  send(data) {
    if(this.readyState!==1)return;
    if(this.name==='INPUT'){
      const m=JSON.parse(data);
      if(m.event_type==='mouse_move'){
        let {x,y}=m.event.to;
        for(let n=0;n<turns;n++) [x,y]=[y,-1-x];
        if(config.relative){
          const previous=this.previous||{x:0,y:0};
          this.previous={x,y};
          let dx=Math.round((x-previous.x)*width/65535),dy=Math.round((y-previous.y)*height/65535);
          const delta=[];
          while((dx||dy)&&delta.length<64){
            const u=Math.max(-127,Math.min(127,dx)),v=Math.max(-127,Math.min(127,dy));
            delta.push({x:u,y:v});dx-=u;dy-=v;
          }
          if(!delta.length)return;
          data=JSON.stringify({event_type:'mouse_relative',event:{delta,squash:true}});
        }else{this.previous=null;m.event.to={x,y};data=JSON.stringify(m);}
      }
    }
    send({id:this.id,wire:data});
  }
  close() {
    if(this.readyState>=2) return;
    this.readyState=2;
    send({id:this.id,close:true});
    queueMicrotask(()=>this.notify('close'));
  }
}
window.WebSocket=Tunnel;
function resize() {
  if(!width || !height) return;
  const w = turns%2 ? height : width, h = turns%2 ? width : height;
  if(screen.width!==w || screen.height!==h){screen.width=w;screen.height=h;}
  const fit=Math.min(innerWidth/w,innerHeight/h),original=1/devicePixelRatio;
  const scale=scaleMode===2?original:scaleMode===1?Math.min(fit,original):fit;
  controlsAPI.overflow=scale>fit+1e-6;
  screen.style.inset=(innerHeight-h*scale)/2+'px auto auto '+(innerWidth-w*scale)/2+'px';
  screen.style.width=w*scale+'px';
  screen.style.height=h*scale+'px';
  controlsAPI.resized?.();
  controlsAPI.position();
}
function saveDisplay(){
  send({layout:innerWidth>innerHeight?'wide':'tall',turns,scaleMode});
}
controlsAPI.fit=()=>{scaleMode=0;resize();saveDisplay();};
let wide=innerWidth>innerHeight;
addEventListener('resize',()=>{
  if(wide!==(innerWidth>innerHeight)&&port){wide=!wide;send({orientation:true});}
  resize();
});
function paint(s,frame,w,h) {
  if(session!==s || !(w>0 && h>0) || w*h>16777216) return;
  if(w!==width||h!==height) {width=w;height=h;resize();}
  ctx.save();
  ctx.translate(screen.width/2,screen.height/2);
  ctx.rotate(turns*Math.PI/2);
  ctx.drawImage(frame,-w/2,-h/2,w,h);
  ctx.restore();
  if(screen.hidden) {screen.hidden=false;send({status:s.mode});}
  s.last=performance.now();s.frames++;reconnect=0;
}
function stop() {
  stopRecording();
  const s=session;
  session=null;
  if(!s)return;
  if(s.native&&s.socket)send({nativeId:s.socket.id,closeVideo:true});
  controlsAPI.video=false;
  clearInterval(s.watch);
  clearInterval(s.keep);
  clearTimeout(s.retry);
  s.socket?.close();
  if(s.decoder?.state!=='closed')s.decoder?.close();
  s.peer?.close();
  s.local?.getTracks().forEach(t=>t.stop());
  player.srcObject=null;
  screen.hidden=true;
  ctx.clearRect(0,0,screen.width,screen.height);
  for(const socket of pending.values())if(socket.name==='INPUT')socket.close();
}
function failed(s) {
  if(session!==s)return;
  stop();
  if(s.mode==='Direct H.264' && config.auto) return start(true);
  if(reconnect++<2) {
    send({status:'连接中断，正在重连…'});
    session={};
    session.retry=setTimeout(()=>start(config.rtc),reconnect*1500);
  } else send({status:'连接失败，点此重试'});
}
function direct(s) {
  const ws=s.socket=new Tunnel('VIDEO');
  if(s.native)send({nativeId:ws.id,openVideo:true,rtc:false});
  let ready=false,misses=0,waitKey=true,stamp=0;
  ws.onclose=()=>failed(s);
  ws.onmessage=e=>{
    if(session!==s)return;
    try {
      if(typeof e.data==='string'){
        const msg=JSON.parse(e.data);
        if(msg.event_type!=='media'||ready)return;
        if(msg.event?.video?.h264==null||(!s.native&&!window.VideoDecoder))return failed(s);
        ready=true;
        ws.send(JSON.stringify({event_type:'start',event:{type:'video',format:'h264'}}));
        s.keep=setInterval(()=>{
          if(misses===0)s.sent=performance.now();
          ws.send('heartbeat');
          if(++misses>=5)failed(s);
        },1000);
        return;
      }
      if(!ready)return;
      const a=e.data;
      if(a[0]===255){s.rtt=misses===1?Math.round(performance.now()-s.sent):null;misses=0;return;}
      if(a[0]!==1||a.length<3)return;
      s.bytes+=a.length-2;
      let key=!!a[1], codec;
      for(let i=2;i<a.length-3;i++){
        if(a[i]||a[i+1]||a[i+2]!==1)continue;
        const type=a[i+3]&31;
        if(type===5){key=true;break;}
        if(type===7&&i+6<a.length)
          codec='avc1.'+Array.from(a.subarray(i+4,i+7),b=>b.toString(16).padStart(2,'0')).join('');
        if(type===1)break;
      }
      if(codec && codec!==s.codec){
        s.decoder?.close();
        s.codec=codec;
        waitKey=true;
        s.decoder=new VideoDecoder({output:frame=>{
          try{paint(s,frame,frame.displayWidth,frame.displayHeight);}finally{frame.close();}
        },error:()=>failed(s)});
        s.decoder.configure({codec,optimizeForLatency:true,hardwareAcceleration:'prefer-hardware'});
      }
      if(!s.decoder)return;
      if(s.decoder.decodeQueueSize>6)waitKey=true;
      if(!key&&waitKey)return;
      waitKey=false;
      stamp=Math.max(stamp+1,Math.round(performance.now()*1000));
      s.decoder.decode(new EncodedVideoChunk({type:key?'key':'delta',timestamp:stamp,data:a.subarray(2)}));
    } catch {failed(s);}
  };
}
async function janus(s) {
  const ws=s.socket=new Tunnel('JANUS');
  const servers=config.ice||{};
  const iceServers=[];
  for(const item of servers.iceServers||[servers]){
    const urls=[item.uris||item.urls||item.url].flat().filter(u=>typeof u==='string'&&/^(stun|turn|turns):/i.test(u));
    if(urls.length)iceServers.push({urls,username:item.username,credential:item.credential||item.password});
  }
  if(s.native)send({nativeId:ws.id,openVideo:true,rtc:true,servers:iceServers});
  const pc=s.peer=s.native?null:new RTCPeerConnection({iceServers});
  let sid,handle,tx=0,create,attach,remote=false;
  const queued=[];
  const post=(janus,body={})=>{
    const transaction='tx'+(++tx);
    ws.send(JSON.stringify({janus,transaction,session_id:sid,handle_id:handle,...body}));
    return transaction;
  };
  const message=(request,params)=>post('message',{body:{request,params}});
  ws.onopen=()=>{create=post('create');};
  ws.onclose=()=>failed(s);
  if(s.native){
    s.answer=sdp=>post('message',{body:{request:'start'},jsep:{type:'answer',sdp}});
    s.trickle=candidate=>post('trickle',{candidate});
  }else{
  pc.onicecandidate=e=>post('trickle',{candidate:e.candidate?.toJSON()||{completed:true}});
  pc.onconnectionstatechange=()=>{if(pc.connectionState==='failed') failed(s);};
  const stream=new MediaStream();
  player.srcObject=stream;
  player.muted=!config.audio;
  pc.ontrack=e=>{
    stream.addTrack(e.track);
    player.play().catch(()=>failed(s));
    if(e.track.kind!=='video')return;
    const draw=()=>{
      if(s!==session)return;
      if(player.readyState>=2)paint(s,player,player.videoWidth,player.videoHeight);
      if(player.requestVideoFrameCallback)player.requestVideoFrameCallback(draw);
      else requestAnimationFrame(draw);
    };
    draw();
  };
  }
  async function received(text) {
    if(session!==s)return;
    const m=JSON.parse(text);
    if(['error','hangup','detached','timeout'].includes(m.janus)||m.plugindata?.data?.error)return failed(s);
    if(m.janus==='success'&&Number.isSafeInteger(m.data?.id)){
      if(sid==null&&create&&m.transaction===create){
        sid=m.data.id;
        attach=post('attach',{plugin:'janus.plugin.ustreamer',opaque_id:'touch-'+Date.now()});
      }else if(handle==null&&attach&&m.transaction===attach){
        handle=m.data.id;
        message('features');
        message('watch',{orientation:0,audio:config.audio,video:true,mic:config.mic,camera:config.camera,video_format:0});
        s.keep=setInterval(()=>ws.send(JSON.stringify({janus:'keepalive',session_id:sid,transaction:'tx'+(++tx)})),15000);
      }
    }
    if(m.janus==='trickle'&&m.candidate?.candidate){
      if(s.native)return send({nativeId:ws.id,candidate:m.candidate});
      if(remote)await pc.addIceCandidate(m.candidate);
      else if(queued.length<128)queued.push(m.candidate);
    }
    if(m.janus==='event'&&m.jsep?.type==='offer'&&handle!=null){
      if(s.native)return send({nativeId:ws.id,offer:m.jsep.sdp});
      await pc.setRemoteDescription(m.jsep);
      remote=true;
      for(const candidate of queued.splice(0))await pc.addIceCandidate(candidate);
      if((config.mic||config.camera)&&!s.local){
        const local=await navigator.mediaDevices.getUserMedia({audio:!!config.mic,video:!!config.camera});
        if(session!==s){local.getTracks().forEach(t=>t.stop());return;}
        s.local=local;
        for(const track of local.getTracks())pc.addTrack(track,local);
      }
      const answer=await pc.createAnswer();
      await pc.setLocalDescription(answer);
      post('message',{body:{request:'start'},jsep:answer});
    }
  }
  let messages=Promise.resolve();
  ws.onmessage=e=>{messages=messages.then(()=>received(e.data)).catch(()=>failed(s));};
}
function fallback(s){
  if(s!==session)return;
  config.native=false;
  send({fallback:true});
  start(s.mode==='WebRTC');
}
function inbound(s,v){
  s.codec=v.mimeType?.split('/')[1];
  s.bytes=v.bytesReceived-(s.previous??v.bytesReceived);s.previous=v.bytesReceived;
  const lost=v.packetsLost-s.lost,received=v.packetsReceived-s.received;
  s.lost=v.packetsLost;s.received=v.packetsReceived;
  s.lossPercent=lost>=0&&received>=0&&lost+received>0?100*lost/(lost+received):null;
  s.loss=s.lossPercent==null?null:s.lossPercent.toFixed(1)+'%';
}
function start(rtc) {
  stop();
  const s=session={native:!!config.native,mode:rtc?'WebRTC':'Direct H.264',last:performance.now(),bytes:0,frames:0};
  send({status:'正在连接 '+s.mode+'…'});
  s.watch=setInterval(async()=>{
    if(performance.now()-s.last>(rtc?20000:8000))return s.native?fallback(s):failed(s);
    if(s.native&&s.socket&&rtc)send({nativeId:s.socket.id,stats:true});
    if(s.peer){
      try{
        const stats=await s.peer.getStats();
        if(session!==s)return;
        stats.forEach(v=>{
          if(v.type==='inbound-rtp'&&v.kind==='video'){
            inbound(s,{...v,mimeType:stats.get(v.codecId)?.mimeType});
          }
          if(v.type==='candidate-pair'&&v.nominated&&v.state==='succeeded'&&Number.isFinite(v.currentRoundTripTime))
            s.rtt=Math.round(v.currentRoundTripTime*1000);
        });
      }catch{}
    }
    if(!screen.hidden){
      controlsAPI.stats={metrics:s.mode,codec:s.codec,sound:!!config.audio,fps:s.frames,kbps:Math.round(s.bytes*.008),loss:s.loss,lossPercent:s.lossPercent,rtt:s.rtt,w:width,h:height};
      controlsAPI.refresh?.();
      send(controlsAPI.stats);
    }
    s.frames=0;s.bytes=0;
  },1000);
  if(rtc){
    s.iceRequest=++sequence;
    send({iceRequest:s.iceRequest});
  }else direct(s);
}
let recorder;
function stopRecording(){
  if(recorder?.state==='recording')recorder.stop();
}
function record(){
  if(recorder||screen.hidden||!window.MediaRecorder||!screen.captureStream)return send({record:'error'});
  try{
    const mime=['video/mp4;codecs=avc1.42E01E','video/webm;codecs=vp8'].find(t=>MediaRecorder.isTypeSupported(t));
    if(!mime)throw Error();
    const stream=screen.captureStream(30);
    const r=recorder=new MediaRecorder(stream,{mimeType:mime,videoBitsPerSecond:4000000});
    let writes=Promise.resolve(),failed=false;
    r.ondataavailable=e=>{
      if(!e.data.size)return;
      writes=writes.then(async()=>{
        const raw=new Uint8Array(await e.data.arrayBuffer());
        for(let i=0;i<raw.length;i+=262144){
          const part=raw.subarray(i,i+262144),packet=new Uint8Array(part.length+1);
          packet[0]=82;packet.set(part,1);port.postMessage(packet.buffer);
        }
      }).catch(()=>{failed=true;stopRecording();});
    };
    r.onerror=()=>{failed=true;};
    r.onstop=async()=>{
      stream.getTracks().forEach(t=>t.stop());
      await writes;recorder=null;send({record:failed?'error':'done'});
    };
    r.start(750);
    // An unchanged desktop may produce no frames after captureStream() starts.
    ctx.drawImage(screen,0,0);
    stream.getVideoTracks()[0].requestFrame?.();
    send({record:mime.includes('mp4')?'mp4':'webm'});
  }catch{recorder=null;send({record:'error'});}
}
function command(m){
  if(m.nativeId){
    const s=session;
    if(!s?.native||s.socket?.id!==m.nativeId)return;
    if(m.failure)return fallback(s);
    if(m.answer)s.answer(m.answer);
    if(m.candidate)s.trickle(m.candidate);
    if(m.stats){
      if(Number.isFinite(m.stats.bytesReceived))inbound(s,m.stats);
      s.rtt=Number.isFinite(m.stats.rtt)?Math.round(m.stats.rtt*1000):null;
    }
    if(m.frames){
      const first=screen.hidden;
      controlsAPI.video=true;
      screen.hidden=false;
      if(first||width!==m.width||height!==m.height){
        width=m.width;height=m.height;resize();
      }
      if(first)send({status:s.mode+' · 原生'});
      s.last=performance.now();s.frames+=m.frames;s.bytes+=m.bytes;reconnect=0;
    }
    return;
  }
  if(m.device){controlsAPI.device=m.device;controlsAPI.refresh?.();}
  if(m.options)controlsAPI.apply(m.options);
  if(m.iceRequest&&session?.iceRequest===m.iceRequest){
    config.ice=m.ice;
    const s=session;
    janus(s).catch(()=>failed(s));
  }
  if(m.record)record();
  if(m.endRecord)stopRecording();
  if(m.hideControls!=null){
    const ui=document.querySelector('#glkvm-touch-ui');
    if(ui)ui.style.visibility=m.hideControls?'hidden':'';
  }
  if(m.start){config=m;reconnect=0;start(m.rtc);}
  if(config&&typeof m.relative==='boolean')config.relative=m.relative;
  if(m.stop)stop();
  if(m.rotate||m.scaleMode!=null){
    if(m.rotate)turns=(turns+1)%4;
    if(m.scaleMode!=null)scaleMode=m.scaleMode;
    resize();
    saveDisplay();
  }
  if(m.display){
    const layout=m.display[innerWidth>innerHeight?'wide':'tall'];
    turns=layout?.turns||0;scaleMode=layout?.scaleMode||0;resize();
  }
  if(m.snapshot&&!screen.hidden) screen.toBlob(async b=>{if(b)port.postMessage(await b.arrayBuffer());},'image/png');
  if(m.id)pending.get(m.id)?.notify(m.event,m.data);
}
window.addEventListener('message',e=>{
  if(port||e.data!=='desktop'||!e.ports[0])return;
  port=e.ports[0];
  port.onmessage=event=>{
    if(typeof event.data==='string')command(JSON.parse(event.data));
    else {
      const id=new DataView(event.data).getInt32(0);
      pending.get(id)?.notify('message',new Uint8Array(event.data,4));
      send({ack:id});
    }
  };
  send({ready:true});
},{once:true});

// Exercise the packaged decoder and HID bridge with an in-process device, never a real host.
const {chromium}=require('playwright');
const fs=require('node:fs'), path=require('node:path'), assert=require('node:assert/strict');
const read=name=>fs.readFileSync(path.join(__dirname,'../app/build/intermediates/assets/debug/mergeDebugAssets',name),'utf8');
const bridge=read('bridge.js').replace('window.webkit.messageHandlers.touchSurface','({postMessage:receive,surface:receive.surface})')
    .replace('false /* allowLocal */','true').replace('false /* allowHID */','true');
const script='(function(){\n'+read('desktop.js')+'\n('+read('console.js')+
  ')(location.href,false,function(receive,WebSocket,KeyboardEvent){\n'+bridge+'\n},controlsAPI);return true;})()';
(async()=>{
  const browser=await chromium.launch({channel:process.env.CHROME_CHANNEL||undefined,headless:true});
  try{
    const page=await browser.newPage({viewport:{width:390,height:790},hasTouch:true,isMobile:true});
    const errors=[];
    page.on('pageerror',e=>errors.push(e.message));
    await page.route('**/*',route=>route.request().url()==='https://desktop.invalid/'?route.fulfill({
      contentType:'text/html',body:'<meta name=viewport content="width=device-width,initial-scale=1"><style>canvas{position:absolute;inset:0;margin:auto}</style><canvas id=desktop class=stream hidden></canvas>'
    }):route.abort());
    await page.goto('https://desktop.invalid/');
    await page.evaluate(()=>{
      const attach=Element.prototype.attachShadow;
      Element.prototype.attachShadow=function(opts){return window.ui=attach.call(this,opts);};
    });
    assert.equal(await page.evaluate(script),true);
    await page.evaluate(async()=>{
      const {port1,port2}=new MessageChannel();
      const post=m=>port1.postMessage(JSON.stringify(m));
      window.command=post;
      const log=window.log=[];
      window.keys=[];
      const canvas=document.createElement('canvas');
      canvas.width=1280;canvas.height=720;
      const ctx=canvas.getContext('2d');
      ctx.fillStyle='red';ctx.fillRect(0,0,1280,720);
      async function encode(id){
        const encoder=new VideoEncoder({error:e=>{throw e;},output:chunk=>{
          const bytes=new Uint8Array(6+chunk.byteLength);
          new DataView(bytes.buffer).setInt32(0,id);
          bytes[4]=1;bytes[5]=1;chunk.copyTo(bytes.subarray(6));
          port1.postMessage(bytes.buffer);
        }});
        encoder.configure({codec:'avc1.42E01F',width:1280,height:720,avc:{format:'annexb'}});
        const f=new VideoFrame(canvas,{timestamp:0});
        encoder.encode(f,{keyFrame:true});f.close();await encoder.flush();encoder.close();
      }
      let rtc=false,pc;
      port1.onmessage=async e=>{
        if(typeof e.data!=='string'){window.png=new Uint8Array(e.data);return;}
        const m=JSON.parse(e.data);
        log.push(m);
        const id=m.id;
        const reply=data=>post({event:'message',id,data:JSON.stringify(data)});
        if(m.ready){post({options:{left:true,separate:true}});post({start:true,auto:true});}
        if(m.deviceStatus)post({device:{keyboard:'在线',mouse:'在线',hdmi:'已连接',edid:'1920×1080'}});
        if(m.iceRequest)post({iceRequest:m.iceRequest,ice:{}});
        if(m.open)post({event:'open',id});
        if(m.open==='VIDEO')reply({event_type:'media',event:{video:rtc?{}:{h264:{}}}});
        if(m.wire==='heartbeat'||!m.wire)return;
        const f=JSON.parse(m.wire);
        if(f.event_type==='start'){await encode(id);rtc=true;}
        if(f.event_type==='ping')reply({event_type:'pong'});
        if(f.event_type?.startsWith('mouse_'))keys.push(f);
        if(['create','attach'].includes(f.janus))reply({janus:'success',transaction:f.transaction,data:{id:f.janus==='create'?111:222}});
        if(f.body?.request==='watch'){
          pc=new RTCPeerConnection();
          pc.onicecandidate=ev=>{if(ev.candidate)reply({janus:'trickle',candidate:ev.candidate.toJSON()});};
          pc.addTrack(canvas.captureStream(20).getVideoTracks()[0]);
          const offer=await pc.createOffer();await pc.setLocalDescription(offer);
          reply({janus:'event',jsep:offer});
          setInterval(()=>ctx.fillRect(0,0,1280,720),100);
        }
        if(f.jsep)await pc.setRemoteDescription(f.jsep);
        if(f.candidate?.candidate)await pc.addIceCandidate(f.candidate);
      };
      window.postMessage('desktop',location.origin,[port2]);
    });
    const wait=async predicate=>page.waitForFunction(predicate,null,{timeout:7000});
    try{
      await wait(()=>log.some(m=>m.open==='INPUT'));
      await wait(()=>log.some(m=>m.wire?.includes('"ping"')));
      await page.waitForTimeout(150);
      await page.touchscreen.tap(105,370);
      await wait(()=>keys.some(m=>m.event_type==='mouse_button'&&!m.event.state));
      assert.deepEqual(await page.evaluate(()=>keys.filter(m=>m.event_type==='mouse_button').map(m=>m.event.state)),[true,false]);
      const click=title=>page.evaluate(title=>{
        const b=[...ui.querySelectorAll('button')].find(b=>b.getAttribute('aria-label')===title&&!b.closest('[hidden]'));
        if(!b)throw new Error('Missing visible button '+title);
        b.click();
      },title);
      assert.equal(await page.evaluate(()=>ui.querySelector('.pad').classList.contains('left-handed')),true);
      await click('画面与媒体');
      await wait(()=>log.some(m=>m.tools));
      await click('连接状态');
      await wait(()=>ui.querySelector('.panel').textContent.includes('1920×1080'));
      await click('趋势与诊断');
      await wait(()=>log.some(m=>m.trends));
      await click('更多操作');await click('框选画面范围');
      await page.mouse.move(55,320);await page.mouse.down();
      await page.mouse.move(310,466,{steps:4});await page.mouse.up();
      await click('应用');
      await wait(()=>Math.abs(ui.querySelector('.touch').offsetWidth-255)<2);
      await click('更多操作');await click('框选画面范围');await click('恢复自动');
      await wait(()=>ui.querySelector('.touch').offsetWidth===390);
      await click('更多操作');await click('组合键与收藏');
      await page.evaluate(()=>ui.querySelector('input').value='Ctrl+Shift+T');
      await click('保存组合键');
      await wait(()=>log.some(m=>m.options?.custom?.includes('Ctrl+Shift+T')));
      await click('添加常用文本');
      await page.evaluate(()=>{
        const inputs=ui.querySelectorAll('.panel input');
        inputs[0].value='短语';inputs[1].value='aB@';
      });
      await click('保存常用文本');await click('下移 短语');
      await wait(()=>log.some(m=>m.options?.shelfOrder?.[1]==='短语'));
      await click('收藏 短语');
      await wait(()=>log.some(m=>m.options?.favorites?.[0]==='短语'));
      await click('打开快捷键');
      await click('短语');await click('取消');
      assert.equal(await page.evaluate(()=>log.some(m=>m.wire?.includes('"KeyA"'))),false);
      await click('短语');await click('键入');
      await click('Ctrl+Shift+T');await click('数字');await click('7');await click('收起键盘');
      await wait(()=>log.some(m=>m.wire?.includes('"Numpad7"')));
      await wait(()=>['KeyA','KeyB','Digit2'].every(code=>log.some(m=>m.wire?.includes(code))));
      await wait(()=>log.some(m=>m.wire?.includes('"KeyT"')));
      await click('远程键盘');await click('系统');
      await wait(()=>log.some(m=>m.typeText));
      await page.evaluate(()=>command({scaleMode:2}));
      await wait(()=>!ui.querySelector('.restore').hidden);
      await page.evaluate(()=>ui.querySelector('.restore').click());
      await wait(()=>log.some(m=>m.scaleMode===0)&&ui.querySelector('.restore').hidden);
      await page.evaluate(()=>command({snapshot:true}));
      await wait(()=>window.png);
      assert.deepEqual(await page.evaluate(()=>Array.from(png.slice(0,4))),[137,80,78,71]);
      await page.evaluate(()=>command({record:true}));
      await wait(()=>log.some(m=>m.record==='webm'||m.record==='mp4'));
      await page.waitForTimeout(200);
      await page.evaluate(()=>document.querySelector('canvas').getContext('2d').fillRect(0,0,20,20));
      await page.waitForTimeout(450);
      await page.evaluate(()=>command({endRecord:true}));
      await wait(()=>log.some(m=>m.record==='done'));
      assert.equal(await page.evaluate(()=>png[0]),82);
      await page.evaluate(()=>command({rotate:true}));
      await wait(()=>document.querySelector('canvas').width===720);
      await page.evaluate(()=>command({start:true,auto:true}));
      await wait(()=>log.some(m=>m.status==='WebRTC'));
      await page.evaluate(()=>command({start:true,native:true,auto:true,rtc:true}));
      await wait(()=>log.some(m=>m.openVideo&&m.rtc));
      await wait(()=>log.some(m=>m.offer));
      await page.evaluate(()=>{
        const nativeId=log.find(m=>m.openVideo).nativeId;
        command({nativeId,frames:4,width:1024,height:768,bytes:0});
      });
      await wait(()=>log.some(m=>m.position&&m.turns===1&&m.w>0&&m.h>0));
      await page.evaluate(()=>{
        const nativeId=log.find(m=>m.openVideo).nativeId;
        command({nativeId,failure:true});
        command({nativeId,frames:4,width:10,height:10,bytes:0});
      });
      await wait(()=>log.some(m=>m.fallback)&&log.filter(m=>m.status==='WebRTC').length===2);
      await wait(()=>{const c=document.querySelector('#desktop');return c.width>=90&&c.height>c.width;});
      await page.evaluate(()=>command({stop:true}));
      await wait(()=>document.querySelector('canvas').hidden);
      assert.deepEqual(errors,[]);
      console.log('H.264, HID, trim, shelf, keypad, PNG, recording, rotation, mock native frames, WebRTC fallback and teardown passed');
    }catch(e){console.error(errors,await page.evaluate(()=>window.log.slice(-10).map(({wire,...m})=>m)));throw e;}
  }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});

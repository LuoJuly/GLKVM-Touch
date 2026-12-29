const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync('App/Resources/bridge.js','utf8');

function load(hostname = 'cn1.glkvm.cn', options = {}) {
  const out = [], reports = [], listeners = {}, vpListeners = {}, sockets = [], timers = [];
  const protocol = options.protocol || 'https:';
  const host = hostname + (options.port ? `:${options.port}` : '');
  const origin = `${protocol}//${host}`;
  let code = source;
  if (options.allowHID) {
    const trusted = options.hidOrigin || origin;
    const expr = protocol === 'https:' ? `location.origin === '${trusted}'` : 'false';
    code = code.replace('false /* allowHID */', expr);
  }
  if (options.allowLocal) {
    const expr = protocol === 'https:' ? `location.origin === '${origin}'` : 'false';
    code = code.replace('false /* allowLocal */', expr);
  }
  class MockSocket {
    constructor(url) {
      this.url = url; this.sent = []; this.closed = false;
      this.onopen = this.onmessage = this.onclose = this.onerror = null;
      sockets.push(this);
    }
    send(data) { this.sent.push(String(data)); }
    close() { this.closed = true; }
  }
  let arrow = null;
  const element = () => {
    const el = {style:{}, appendChild(){}, setAttribute(){}, isConnected:true};
    if (!arrow) arrow = el;
    return el;
  };
  const videoRect = {left:20,top:10,width:320,height:400};
  const video = {
    tagName:'VIDEO',isConnected:true,videoWidth:1920,videoHeight:1080,
    getBoundingClientRect(){return videoRect},
    closest:()=>null, dispatchEvent(e){out.push(e)}
  };
  const candidates = options.candidates || [video];
  class Event {
    constructor(type, args){this.type=type; Object.assign(this,args)}
  }
  const documentElement = {style:{},appendChild(){},isConnected:true};
  if (options.documentElementRect) documentElement.getBoundingClientRect = options.documentElementRect;
  const document = {
    hidden:false,documentElement,
    createElement:element,createElementNS:element,
    querySelectorAll:sel => sel === 'footer,div,section,p,span,aside' ? (options.footers || []) : candidates,
    addEventListener:(k,f)=>listeners[k]=f
  };
  if (options.elementsFromPoint) document.elementsFromPoint = options.elementsFromPoint;
  const visualViewport = options.visualViewport || {scale:1};
  if (typeof visualViewport.addEventListener !== 'function') {
    visualViewport.addEventListener = (k,f)=>vpListeners[k]=f;
  }
  const g = {
    location:{protocol,hostname,host,origin,pathname:options.pathname || '/',href:origin+(options.pathname||'/')},
    crypto:{getRandomValues:arr=>arr},
    webkit:{messageHandlers:{touchSurface:{postMessage:m=>{reports.push(m); if (!arrow && m && m.ready) { /* noop */ }}}}},
    document, visualViewport,
    getComputedStyle: options.getComputedStyle || (()=>({objectFit:'contain'})),
    MouseEvent:Event,WheelEvent:Event,PointerEvent:Event,KeyboardEvent:Event,
    innerWidth: options.innerWidth ?? 390, innerHeight: options.innerHeight ?? 600,
    scrollX: options.scrollX ?? 0, scrollY: options.scrollY ?? 0,
    addEventListener:document.addEventListener,setInterval() {},
    setTimeout: options.setTimeout || ((fn, ms) => { const timer = {fn, ms, cleared:false}; timers.push(timer); return timer; }),
    clearTimeout: options.clearTimeout || (timer => { if (timer) timer.cleared = true; })
  };
  if (options.webSocket === null) {
    delete g.WebSocket;
  } else if (options.allowHID || options.webSocket) {
    g.WebSocket = options.webSocket || MockSocket;
  }
  if (options.top !== undefined) g.top = options.top;
  if (options.frameElement !== undefined) g.frameElement = options.frameElement;
  g.parent = options.parent !== undefined ? options.parent : (options.top !== undefined ? options.top : g);
  g.window = g;
  vm.runInNewContext(code,g);
  const send = (op, x=0,y=0,button=0) => g.touchInput(reports[0].id,{op,x,y,button});
  const firstSocket = () => sockets[0];
  const trigger = (name, payload) => {
    const socket = sockets[sockets.length - 1];
    assert.ok(socket, 'expected a WebSocket');
    const handler = socket[name];
    if (typeof handler === 'function') handler(payload);
  };
  return {g,reports,out,send,listeners,vpListeners,video,videoRect,arrow,sockets,timers,firstSocket,trigger};
}
function fakeMedia(tag, rect, source, style, extra = {}) {
  return {
    tagName: tag, isConnected: true, style: style || {},
    width: source.w, height: source.h,
    videoWidth: tag === 'VIDEO' ? source.w : 0, videoHeight: tag === 'VIDEO' ? source.h : 0,
    naturalWidth: tag === 'IMG' ? source.w : 0, naturalHeight: tag === 'IMG' ? source.h : 0,
    getBoundingClientRect(){ return {left:rect.left, top:rect.top, width:rect.width, height:rect.height}; },
    closest: extra.closest || (() => null),
    dispatchEvent(){}, parentElement: extra.parentElement || null,
    id: extra.id || '', className: extra.className || '',
    getAttribute(k){ return extra.attrs ? extra.attrs[k] : null; },
    hidden: !!extra.hidden
  };
}
function fakeBox(rect, style, parentElement = null) {
  return {tagName: 'DIV', parentElement, style: style || {}, getBoundingClientRect(){ return rect; }};
}
function fakeFooter(rect, text, extra = {}) {
  const props = new Map([['display', 'block']]);
  const style = {
    display: 'block',
    getPropertyValue(k){ return props.get(k) || ''; },
    getPropertyPriority(){ return ''; },
    setProperty(k, v){ props.set(k, v); style[k] = v; },
    removeProperty(k){ props.delete(k); delete style[k]; }
  };
  return {
    tagName: 'DIV', isConnected: true, style, innerText: text, textContent: text,
    getBoundingClientRect(){ return rect; }, querySelector(){ return null; },
    contains(){ return false; }, parentElement: null, ...extra
  };
}
const approx = (a, b, eps = 1e-3) => assert.ok(Math.abs(a - b) <= eps, `${a} != ${b}`);
const mouseEvents = list => list.filter(e => ['mousemove','mousedown','mouseup','wheel'].includes(e.type));
function tipFromTransform(value) {
  const n = (value.match(/[-+]?(?:[0-9]+[.]?[0-9]*|[.][0-9]+)(?:[eE][-+]?[0-9]+)?/g) || []).map(Number);
  return {x: n[0] + n[2], y: n[1] + n[3], sx: n[2], sy: n[3]};
}
test('host boundary and frame isolation',()=>{
  assert.equal(load('fakeglkvm.cn').g.touchInput,undefined);
  const {g,reports,out} = load();
  assert.equal(reports[0].ready,true);
  g.touchInput('other',{op:'down',button:0});
  assert.equal(out.length,0);
});
test('keyboard chord releases in reverse order',()=>{
  const {g,reports,out} = load();
  g.touchInput(reports[0].id,{op:'keys',codes:['ControlLeft','KeyC']});
  assert.deepEqual(out.map(e=>e.code),['ControlLeft','KeyC','KeyC','ControlLeft']);
  assert.deepEqual(out.map(e=>e.type),['keydown','keydown','keyup','keyup']);
  assert.equal(out[1].ctrlKey,true);
  assert.equal(out.at(-1).ctrlKey,false);
});
test('hardware pointer mapping and Ctrl held across clicks',()=>{
  const {send,out,listeners}=load();
  send('point',180/390,210/600);
  assert.deepEqual([out.at(-1).clientX,out.at(-1).clientY],[180,210]);
  send('keyDown',0,0,224);
  send('down');send('up');send('down');send('up');
  send('keyDown',0,0,6);
  assert.equal(out.at(-1).ctrlKey,true);
  assert.equal(out.at(-1).code,'KeyC');
  listeners.blur();
  assert.deepEqual(out.filter(e=>e.type==='keyup').map(e=>e.code),['KeyC','ControlLeft']);
});
test('letterbox, edge clamping and zoom',()=>{
  const {g,send,out} = load();
  send('center');
  assert.deepEqual([out.at(-1).clientX,out.at(-1).clientY],[180,210]);
  g.visualViewport.scale=2;
  send('move',40,-60);
  assert.deepEqual([out.at(-1).clientX,out.at(-1).clientY],[200,180]);
  send('move',500,-500);
  assert.deepEqual([out.at(-1).clientX,out.at(-1).clientY],[339,120]);
});
test('drag has one press and release, including on focus loss',()=>{
  const {send,out,listeners} = load();
  send('down'); send('move',10,10);
  assert.equal(out.at(-1).buttons,1);
  listeners.blur(); send('up');
  assert.deepEqual(out.filter(e=>e.type.startsWith('mouse')).map(e=>e.type),
    ['mousemove','mousedown','mousemove','mouseup']);
  assert.equal(out.at(-1).buttons,0);
});
test('moving after zoom brings an off-screen pointer back into view',()=>{
  const {send,out,g} = load();
  send('move',-850,-850);
  g.visualViewport={scale:3,offsetLeft:155,offsetTop:170,width:120,height:140};
  send('move',3,2);
  assert.deepEqual([out.at(-1).clientX,out.at(-1).clientY],[155,170]);
});
test('right, middle, wheel and hidden page cleanup',()=>{
  const {send,out,g,listeners,reports} = load();
  for(const b of [1,2]) {
    send('down',0,0,b);
    assert.equal(out.at(-1).buttons,b===1?4:2);
    send('up');
    assert.equal(out.at(-1).button,b);
  }
  send('wheel',0,-120);
  assert.equal(out.at(-1).deltaY,-120);
  assert.equal(out.at(-1).deltaX,0);
  send('wheel',120,0);
  assert.equal(out.at(-1).deltaY,0);
  assert.equal(out.at(-1).deltaX,120);
  send('wheel',-240,240);
  assert.equal(out.at(-1).deltaX,-240);
  assert.equal(out.at(-1).deltaY,240);
  send('down');g.document.hidden=true;listeners.visibilitychange();
  assert.equal(out.at(-1).type,'mouseup');
  assert.equal(reports.at(-1).ready,false);
});
test('preview updates arrow with no pointer or scroll events',()=>{
  const {g,reports,out,arrow}=load();
  const id=reports[0].id;
  assert.equal(out.length,0);
  g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(out.length,0);
  assert.equal(arrow.style.display,'block');
  assert.match(arrow.style.transform,/translate\(/);
  g.touchInput(id,{op:'preview',x:0.6,y:0.4});
  assert.equal(out.length,0);
  g.touchInput(id,{op:'show'});
  assert.equal(out.length,0);
});
test('zoomed panned letterbox clamps edges and flips arrow around tip',()=>{
  const {g,reports,out,vpListeners,arrow}=load();
  const vp=g.visualViewport;
  vp.scale=2;vp.offsetLeft=50;vp.offsetTop=150;vp.width=300;vp.height=200;
  vpListeners.resize();
  const bounds=reports.at(-1).bounds;
  approx(bounds.x,0,1e-4);approx(bounds.y,0,1e-4);
  approx(bounds.width,290/300,1e-3);approx(bounds.height,150/200,1e-3);
  const id=reports[0].id;
  g.touchInput(id,{op:'preview',x:1,y:1});
  const tip=tipFromTransform(arrow.style.transform);
  approx(tip.x,339,1e-4);approx(tip.y,299,1e-4);
  approx(tip.sx,-320/1920,1e-6);approx(tip.sy,-320/1920,1e-6);
  assert.ok(/^inset\(/.test(arrow.style.clipPath));
  assert.equal(out.length,0);
  g.touchInput(id,{op:'preview',x:0,y:0});
  const topLeft=tipFromTransform(arrow.style.transform);
  approx(topLeft.x,50,1e-4);approx(topLeft.y,150,1e-4);
  approx(topLeft.sx,320/1920,1e-6);approx(topLeft.sy,320/1920,1e-6);
  g.touchInput(id,{op:'preview',x:1,y:1});
  g.touchInput(id,{op:'down',button:0});
  const downMouse=mouseEvents(out);
  assert.deepEqual(downMouse.map(e=>e.type),['mousemove','mousedown']);
  for(const e of downMouse){approx(e.clientX,339,1e-4);approx(e.clientY,299,1e-4);}
  g.touchInput(id,{op:'up'});
});
test('same coords for preview down point and wheel under zoom',()=>{
  const {g,reports,out,vpListeners}=load();
  const vp=g.visualViewport;
  vp.scale=2;vp.offsetLeft=50;vp.offsetTop=150;vp.width=300;vp.height=200;
  vpListeners.resize();
  const id=reports[0].id;
  g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(out.length,0);
  g.touchInput(id,{op:'down',button:0});
  let ms=mouseEvents(out);
  assert.deepEqual(ms.map(e=>e.type),['mousemove','mousedown']);
  for(const e of ms){approx(e.clientX,200,1e-4);approx(e.clientY,250,1e-4);}
  g.touchInput(id,{op:'point',x:0.6,y:0.5});
  ms=mouseEvents(out);
  const moved=ms.at(-1);
  assert.equal(moved.type,'mousemove');assert.equal(moved.buttons,1);
  approx(moved.clientX,230,1e-4);approx(moved.clientY,250,1e-4);
  g.touchInput(id,{op:'up'});
  const released=mouseEvents(out).at(-1);
  assert.equal(released.type,'mouseup');
  assert.equal(released.button,0);assert.equal(released.buttons,0);
  approx(released.clientX,230,1e-4);approx(released.clientY,250,1e-4);
  const beforePreview=out.length;
  g.touchInput(id,{op:'preview',x:0.6,y:0.5});
  assert.equal(out.length,beforePreview);
  g.touchInput(id,{op:'wheel',y:-120,button:0});
  let wheel=mouseEvents(out.slice(beforePreview));
  assert.deepEqual(wheel.map(e=>e.type),['mousemove','wheel']);
  for(const e of wheel){approx(e.clientX,230,1e-4);approx(e.clientY,250,1e-4);}
  assert.equal(wheel[1].deltaY,-120);
  assert.equal(wheel[1].deltaX,0);
  const beforeHorizontal=out.length;
  g.touchInput(id,{op:'wheel',x:240,y:-120,button:0});
  wheel=mouseEvents(out.slice(beforeHorizontal));
  assert.deepEqual(wheel.map(e=>e.type),['mousemove','wheel']);
  assert.equal(wheel[1].deltaX,240);
  assert.equal(wheel[1].deltaY,-120);
});
test('Ctrl+wheel chord keeps ctrlKey for DOM fallback without stuck modifiers',()=>{
  const {send,out}=load();
  send('keyDown',0,0,224);
  send('wheel',0,120);
  assert.equal(out.at(-1).type,'wheel');
  assert.equal(out.at(-1).deltaY,120);
  assert.equal(out.at(-1).ctrlKey,true);
  send('keyUp',0,0,224);
  send('wheel',0,120);
  assert.equal(out.at(-1).ctrlKey,false);
  assert.deepEqual(out.filter(e=>e.type==='keyup').map(e=>e.code),['ControlLeft']);
});
test('left and right held point masks and single release',()=>{
  const {g,reports,out}=load();
  const id=reports[0].id;
  g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  g.touchInput(id,{op:'down',button:0});
  g.touchInput(id,{op:'point',x:0.6,y:0.5});
  g.touchInput(id,{op:'up'});
  g.touchInput(id,{op:'down',button:2});
  g.touchInput(id,{op:'point',x:0.4,y:0.5});
  g.touchInput(id,{op:'up'});
  const ms=mouseEvents(out);
  const moves=ms.filter(e=>e.type==='mousemove');
  const downs=ms.filter(e=>e.type==='mousedown');
  const ups=ms.filter(e=>e.type==='mouseup');
  assert.deepEqual(downs.map(e=>[e.button,e.buttons]),[[0,1],[2,2]]);
  assert.deepEqual(ups.map(e=>[e.button,e.buttons]),[[0,0],[2,0]]);
  assert.equal(moves.length,4);
  assert.equal(moves[1].buttons,1);
  assert.equal(moves[3].buttons,2);
  approx(moves[1].clientX,234,1e-4);
  approx(moves[3].clientX,156,1e-4);
});
test('bounds notifications are stable and update only on geometry changes',()=>{
  const {g,reports,out,vpListeners,listeners}=load();
  assert.equal(reports.length,1);
  const b0=reports[0].bounds;
  approx(b0.x,20/390,1e-3);approx(b0.y,120/600,1e-3);
  approx(b0.width,320/390,1e-3);approx(b0.height,180/600,1e-3);
  approx(reports[0].full.width,320/390,1e-3);
  approx(reports[0].full.height,180/600,1e-3);
  assert.equal(reports[0].source.width,1920);
  assert.equal(reports[0].source.height,1080);
  assert.equal(out.length,0);
  listeners.resize();listeners.scroll();vpListeners.resize();vpListeners.scroll();listeners.resize();
  assert.equal(reports.length,1);
  assert.equal(out.length,0);
  const vp=g.visualViewport;
  vp.scale=2;vp.offsetLeft=50;vp.offsetTop=150;vp.width=300;vp.height=200;
  vpListeners.resize();
  assert.equal(reports.length,2);
  assert.equal(reports.at(-1).ready,true);
  approx(reports.at(-1).bounds.x,0,1e-4);approx(reports.at(-1).bounds.y,0,1e-4);
  approx(reports.at(-1).bounds.width,290/300,1e-3);
  approx(reports.at(-1).bounds.height,150/200,1e-3);
  vpListeners.scroll();listeners.scroll();vpListeners.resize();
  assert.equal(reports.length,2);
  assert.equal(out.length,0);
});
test('offscreen loss dispatches final held mouseup at last valid coords and suppresses events',()=>{
  const {g,reports,out,vpListeners,listeners,arrow}=load();
  const id=reports[0].id;
  g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  g.touchInput(id,{op:'down',button:0});
  g.touchInput(id,{op:'point',x:0.6,y:0.5});
  const lastMove=mouseEvents(out).filter(e=>e.type==='mousemove').at(-1);
  assert.ok(lastMove);
  const vp=g.visualViewport;
  vp.offsetLeft=1000;vp.offsetTop=1000;vp.width=100;vp.height=100;
  const beforeLoss=out.length;
  listeners.resize();
  const lost=mouseEvents(out.slice(beforeLoss));
  assert.deepEqual(lost.map(e=>e.type),['mouseup']);
  assert.equal(lost[0].button,0);
  assert.equal(lost[0].buttons,0);
  approx(lost[0].clientX,lastMove.clientX,1e-4);
  approx(lost[0].clientY,lastMove.clientY,1e-4);
  assert.equal(reports.at(-1).ready,false);
  assert.equal(arrow.style.display,'none');
  const afterLoss=out.length;
  g.touchInput(id,{op:'down',button:0});
  g.touchInput(id,{op:'move',x:10,y:10});
  g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  g.touchInput(id,{op:'wheel',y:-120,button:0});
  assert.equal(out.length,afterLoss);
  const empty=load();
  empty.g.document.querySelectorAll=()=>[];
  empty.listeners.resize();
  assert.equal(empty.reports.at(-1).ready,false);
  const before=empty.out.length;
  empty.g.touchInput(empty.reports[0].id,{op:'down',button:0});
  empty.g.touchInput(empty.reports[0].id,{op:'point',x:0.5,y:0.5});
  assert.equal(empty.out.length,before);
  assert.equal(empty.arrow.style.display,'none');
});
test('unlabelled large render canvas beats buried decoder and small unrelated media is ignored',()=>{
  const rect={left:20,top:10,width:320,height:400};
  const decoder=fakeMedia('VIDEO',rect,{w:1920,h:1080},{objectFit:'contain'});
  const render=fakeMedia('CANVAS',rect,{w:2560,h:1440},{objectFit:'contain'});
  const small=fakeMedia('CANVAS',{left:0,top:0,width:100,height:80},{w:100,h:80},{objectFit:'contain'});
  const logo=fakeMedia('IMG',{left:300,top:500,width:64,height:64},{w:64,h:64},{objectFit:'contain'});
  const loaded=load('cn1.glkvm.cn',{
    candidates:[small,logo,decoder,render],
    getComputedStyle:el=>el.style||{},
    elementsFromPoint:()=>[render,decoder]
  });
  assert.equal(loaded.reports[0].ready,true);
  assert.equal(loaded.reports[0].source.width,2560);
  assert.equal(loaded.reports[0].source.height,1440);
  approx(loaded.reports[0].full.width,320/390,1e-3);
  approx(loaded.reports[0].full.height,180/600,1e-3);
  approx(loaded.reports[0].bounds.width,320/390,1e-3);
  approx(loaded.reports[0].bounds.height,180/600,1e-3);
  const smallOnly=load('cn1.glkvm.cn',{candidates:[small,logo],getComputedStyle:el=>el.style||{}});
  assert.equal(smallOnly.reports[0].ready,false);
});
test('streamed hinted image is recognized while unrelated logos are ignored',()=>{
  const logo=fakeMedia('IMG',{left:0,top:0,width:32,height:32},{w:128,h:64},{objectFit:'contain'});
  const stream=fakeMedia('IMG',{left:20,top:80,width:320,height:200},{w:1280,h:720},{objectFit:'contain'},{id:'stream-image'});
  const loaded=load('cn1.glkvm.cn',{candidates:[logo,stream],getComputedStyle:el=>el.style||{}});
  assert.equal(loaded.reports[0].ready,true);
  assert.equal(loaded.reports[0].source.width,1280);
  assert.equal(loaded.reports[0].source.height,720);
  const hinted=fakeMedia('IMG',{left:20,top:80,width:320,height:200},{w:1024,h:768},{objectFit:'contain'},{className:'kvm-stream'});
  const loadedHint=load('cn1.glkvm.cn',{candidates:[hinted],getComputedStyle:el=>el.style||{}});
  assert.equal(loadedHint.reports[0].ready,true);
  assert.equal(loadedHint.reports[0].source.width,1024);
});
test('clipped 2560x1440 canvas reports full size source and correct arrow scale',()=>{
  const ancestorRect={left:40,top:150,width:300,height:220};
  const ancestor=fakeBox(ancestorRect,{overflow:'hidden'});
  const canvas=fakeMedia('CANVAS',{left:-40,top:90,width:500,height:500},{w:2560,h:1440},
    {objectFit:'contain'},{parentElement:ancestor});
  const loaded=load('cn1.glkvm.cn',{candidates:[canvas],getComputedStyle:el=>el.style||{}});
  const r0=loaded.reports[0];
  assert.equal(r0.ready,true);
  assert.equal(r0.source.width,2560);assert.equal(r0.source.height,1440);
  approx(r0.bounds.x,40/390,1e-3);
  approx(r0.bounds.y,199.375/600,1e-3);
  approx(r0.bounds.width,300/390,1e-3);
  approx(r0.bounds.height,170.625/600,1e-3);
  approx(r0.full.width,500/390,1e-3);
  approx(r0.full.height,281.25/600,1e-3);
  assert.equal(loaded.out.length,0);
  loaded.g.touchInput(loaded.reports[0].id,{op:'preview',x:0.5,y:0.5});
  const tip=tipFromTransform(loaded.arrow.style.transform);
  approx(tip.x,195,1e-3);approx(tip.y,300,1e-3);
  approx(tip.sx,500/2560,1e-6);approx(tip.sy,500/2560,1e-6);
  const vp=loaded.g.visualViewport;
  vp.scale=2;vp.offsetLeft=30;vp.offsetTop=140;vp.width=350;vp.height=260;
  loaded.vpListeners.resize();
  assert.equal(loaded.reports.length,2);
  const r1=loaded.reports.at(-1);
  assert.equal(r1.source.width,2560);
  approx(r1.full.width,500/350,1e-3);
  ancestorRect.width=320;
  loaded.listeners.scroll();
  assert.equal(loaded.reports.length,3);
  approx(loaded.reports.at(-1).bounds.width,320/350,1e-3);
  loaded.listeners.resize();
  assert.equal(loaded.reports.length,3);
});
test('native viewport overrides stale JS viewport for geometry, clicks, clamping, recovery, root offset and reset',()=>{
  const stale={scale:1,offsetLeft:0,offsetTop:0,width:390,height:600};
  const root={x:0,y:0};
  const videoRect={left:0,top:170,width:390,height:260};
  const seen=[];
  const candidate=fakeMedia('VIDEO',videoRect,{w:600,h:400},{objectFit:'contain'});
  candidate.dispatchEvent=e=>seen.push(e);
  const loaded=load('cn1.glkvm.cn',{
    candidates:[candidate],visualViewport:stale,
    documentElementRect:()=>({left:-root.x,top:-root.y,width:390,height:600}),
    getComputedStyle:el=>el.style||{}
  });
  assert.equal(loaded.reports[0].ready,true);
  approx(loaded.reports[0].bounds.y,170/600,1e-3);
  approx(loaded.reports[0].bounds.height,260/600,1e-3);
  const id=loaded.reports[0].id;
  const before=loaded.reports.length;
  loaded.g.touchViewport({x:0,y:0,width:0,height:600});
  loaded.g.touchViewport({x:NaN,y:0,width:390,height:600});
  assert.equal(loaded.reports.length,before);
  loaded.g.touchViewport({x:32.5,y:60,width:260,height:400});
  assert.equal(loaded.reports.length,before+1);
  let r=loaded.reports.at(-1);
  approx(r.bounds.x,0,1e-3);approx(r.bounds.width,1,1e-3);
  approx(r.bounds.y,110/400,1e-3);approx(r.bounds.height,260/400,1e-3);
  approx(r.full.width,390/260,1e-3);approx(r.full.height,260/400,1e-3);
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(seen.length,0);
  loaded.g.touchInput(id,{op:'down',button:0});
  let ms=mouseEvents(seen);
  assert.deepEqual(ms.map(e=>e.type),['mousemove','mousedown']);
  approx(ms[0].clientX,162.5,1e-3);approx(ms[0].clientY,260,1e-3);
  loaded.g.touchInput(id,{op:'up'});
  seen.length=0;
  loaded.g.touchInput(id,{op:'preview',x:1,y:1});
  loaded.g.touchInput(id,{op:'down',button:0});
  ms=mouseEvents(seen);
  approx(ms[0].clientX,291.5,1e-3);approx(ms[0].clientY,429,1e-3);
  loaded.g.touchInput(id,{op:'up'});
  loaded.g.touchViewport({x:32.5,y:1000,width:260,height:400});
  assert.equal(loaded.reports.at(-1).ready,false);
  loaded.g.touchViewport({x:32.5,y:60,width:260,height:400});
  r=loaded.reports.at(-1);
  assert.equal(r.ready,true);
  approx(r.bounds.y,110/400,1e-3);
  const beforeOffset=loaded.reports.length;
  root.x=20;root.y=30;videoRect.left=-20;videoRect.top=140;
  loaded.g.touchViewport({x:32.5,y:60,width:260,height:400});
  assert.equal(loaded.reports.length,beforeOffset+1);
  approx(loaded.reports.at(-1).bounds.y,110/400,1e-3);
  approx(loaded.reports.at(-1).bounds.height,260/400,1e-3);
  seen.length=0;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  loaded.g.touchInput(id,{op:'down',button:0});
  ms=mouseEvents(seen);
  approx(ms[0].clientX,142.5,1e-3);approx(ms[0].clientY,230,1e-3);
  loaded.g.touchInput(id,{op:'up'});
  root.x=0;root.y=0;videoRect.left=0;videoRect.top=170;
  loaded.g.touchViewport({x:0,y:0,width:390,height:600});
  r=loaded.reports.at(-1);
  assert.equal(r.ready,true);
  approx(r.bounds.y,170/600,1e-3);approx(r.bounds.height,260/600,1e-3);
  seen.length=0;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  loaded.g.touchInput(id,{op:'down',button:0});
  ms=mouseEvents(seen);
  approx(ms[0].clientX,195,1e-3);approx(ms[0].clientY,300,1e-3);
  loaded.g.touchInput(id,{op:'up'});
});
test('native zoom scale applies displayed thresholds and known media survives tiny hide and return',()=>{
  const rect={left:20,top:20,width:80,height:45};
  const candidate=fakeMedia('VIDEO',rect,{w:1280,h:720},{objectFit:'contain'});
  const extra=fakeMedia('VIDEO',{left:200,top:300,width:40,height:22},{w:1280,h:720},{objectFit:'contain'});
  const loaded=load('cn1.glkvm.cn',{
    candidates:[extra,candidate],
    visualViewport:{scale:1,offsetLeft:0,offsetTop:0,width:390,height:600},
    documentElementRect:()=>({left:0,top:0,width:390,height:600}),
    getComputedStyle:el=>el.style||{}
  });
  assert.equal(loaded.reports.at(-1).ready,false);
  loaded.g.touchViewport({x:0,y:0,width:390,height:600,zoom:3});
  assert.equal(loaded.reports.at(-1).ready,true);
  approx(loaded.reports.at(-1).bounds.width,80/390,1e-3);
  approx(loaded.reports.at(-1).bounds.height,45/600,1e-3);
  const id=loaded.reports.at(-1).id;
  const before=loaded.reports.length;
  loaded.g.touchViewport({x:0,y:0,width:390,height:600,zoom:0});
  assert.equal(loaded.reports.length,before);
  rect.left=200;rect.top=100;rect.width=8;rect.height=4.5;
  loaded.listeners.scroll();
  assert.equal(loaded.reports.at(-1).ready,true);
  approx(loaded.reports.at(-1).bounds.x,200/390,1e-3);
  approx(loaded.reports.at(-1).bounds.width,8/390,1e-3);
  approx(loaded.reports.at(-1).bounds.height,4.5/600,1e-3);
  const events=[];
  candidate.dispatchEvent=e=>events.push(e);
  loaded.g.touchInput(id,{op:'point',x:200/390,y:100/600});
  loaded.g.touchInput(id,{op:'down',button:0});
  loaded.g.touchInput(id,{op:'up'});
  assert.equal(events.filter(e=>e.type==='mousedown').length,1);
  approx(events.find(e=>e.type==='mousedown').clientX,200,0.01);
  approx(events.find(e=>e.type==='mousedown').clientY,100,0.01);
  candidate.hidden=true;
  loaded.listeners.scroll();
  assert.equal(loaded.reports.at(-1).ready,false);
  const hiddenCount=loaded.reports.length;
  loaded.g.touchViewport({x:0,y:0,width:390,height:600,zoom:3});
  assert.equal(loaded.reports.at(-1).ready,false);
  assert.equal(loaded.reports.length,hiddenCount);
  candidate.hidden=false;
  loaded.listeners.scroll();
  assert.equal(loaded.reports.at(-1).ready,true);
  approx(loaded.reports.at(-1).bounds.width,8/390,1e-3);
});
test('native mode suppresses JS arrow while keeping events and remote restores it',()=>{
  const {g,reports,out,arrow}=load();
  const id=reports[0].id;
  g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(arrow.style.display,'block');
  g.touchInput(id,{op:'native'});
  assert.equal(arrow.style.display,'none');
  const before=out.length;
  g.touchInput(id,{op:'preview',x:0.6,y:0.5});
  g.touchInput(id,{op:'down',button:0});
  g.touchInput(id,{op:'up'});
  g.touchInput(id,{op:'wheel',y:-120,button:0});
  assert.equal(arrow.style.display,'none');
  assert.ok(mouseEvents(out.slice(before)).some(e=>e.type==='mousedown'));
  assert.ok(mouseEvents(out.slice(before)).some(e=>e.type==='wheel'));
  g.touchInput(id,{op:'remote'});
  assert.equal(arrow.style.display,'block');
  g.touchInput(id,{op:'hide'});
  assert.equal(arrow.style.display,'none');
});
test('WK visual-relative geometry avoids double offsets and maps input after pan and zoom',()=>{
  const vpState={scale:3,offsetLeft:155,offsetTop:170,width:120,height:140};
  const seen=[];
  const candidate=fakeMedia('VIDEO',{left:20,top:120,width:320,height:180},{w:1920,h:1080},{objectFit:'contain'});
  candidate.dispatchEvent=e=>seen.push(e);
  const loaded=load('cn1.glkvm.cn',{
    candidates:[candidate],
    visualViewport:vpState,
    documentElementRect:()=>({left:-vpState.offsetLeft,top:-vpState.offsetTop,width:390,height:600}),
    getComputedStyle:el=>el.style||{}
  });
  const r0=loaded.reports[0];
  assert.equal(r0.ready,true);
  approx(r0.bounds.x,20/120,1e-3);approx(r0.bounds.y,120/140,1e-3);
  approx(r0.bounds.width,100/120,1e-3);approx(r0.bounds.height,20/140,1e-3);
  approx(r0.full.width,320/120,1e-3);approx(r0.full.height,180/140,1e-3);
  assert.equal(r0.source.width,1920);
  const id=loaded.reports[0].id;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(seen.length,0);
  loaded.g.touchInput(id,{op:'down',button:0});
  let ms=mouseEvents(seen);
  assert.deepEqual(ms.map(e=>e.type),['mousemove','mousedown']);
  approx(ms[0].clientX,60,1e-3);approx(ms[0].clientY,120,1e-3);
  loaded.g.touchInput(id,{op:'up'});
  vpState.scale=2;vpState.offsetLeft=20;vpState.offsetTop=30;vpState.width=200;vpState.height=160;
  loaded.vpListeners.resize();
  assert.equal(loaded.reports.length,2);
  const r1=loaded.reports.at(-1);
  approx(r1.bounds.x,20/200,1e-3);approx(r1.bounds.y,120/160,1e-3);
  approx(r1.bounds.width,180/200,1e-3);approx(r1.bounds.height,40/160,1e-3);
  assert.equal(r1.source.width,1920);
  const before=seen.length;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(seen.length,before);
  loaded.g.touchInput(id,{op:'down',button:0});
  ms=mouseEvents(seen.slice(before));
  assert.deepEqual(ms.map(e=>e.type),['mousemove','mousedown']);
  approx(ms[0].clientX,100,1e-3);approx(ms[0].clientY,120,1e-3);
});
test('ordinary layout viewport geometry maps input after pan and zoom',()=>{
  const vpState={scale:3,offsetLeft:155,offsetTop:170,width:120,height:140};
  const scroll={x:12,y:18};
  const seen=[];
  const candidate=fakeMedia('VIDEO',{left:175,top:290,width:320,height:180},{w:1920,h:1080},{objectFit:'contain'});
  candidate.dispatchEvent=e=>seen.push(e);
  const loaded=load('cn1.glkvm.cn',{
    candidates:[candidate],
    visualViewport:vpState,
    scrollX:scroll.x,scrollY:scroll.y,
    documentElementRect:()=>({left:-scroll.x,top:-scroll.y,width:1000,height:1000}),
    getComputedStyle:el=>el.style||{}
  });
  const r0=loaded.reports[0];
  assert.equal(r0.ready,true);
  approx(r0.bounds.x,20/120,1e-3);approx(r0.bounds.y,120/140,1e-3);
  approx(r0.bounds.width,100/120,1e-3);approx(r0.bounds.height,20/140,1e-3);
  const id=loaded.reports[0].id;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(seen.length,0);
  loaded.g.touchInput(id,{op:'down',button:0});
  let ms=mouseEvents(seen);
  approx(ms[0].clientX,215,1e-3);approx(ms[0].clientY,290,1e-3);
  loaded.g.touchInput(id,{op:'up'});
  vpState.scale=2;vpState.offsetLeft=100;vpState.offsetTop=200;vpState.width=220;vpState.height=200;
  loaded.vpListeners.resize();
  assert.equal(loaded.reports.length,2);
  const r1=loaded.reports.at(-1);
  approx(r1.bounds.x,75/220,1e-3);approx(r1.bounds.y,90/200,1e-3);
  approx(r1.bounds.width,145/220,1e-3);approx(r1.bounds.height,110/200,1e-3);
  const before=seen.length;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(seen.length,before);
  loaded.g.touchInput(id,{op:'down',button:0});
  ms=mouseEvents(seen.slice(before));
  assert.deepEqual(ms.map(e=>e.type),['mousemove','mousedown']);
  approx(ms[0].clientX,210,1e-3);approx(ms[0].clientY,300,1e-3);
});
test('same-origin iframe reports are projected to top viewport and input maps back to child coordinates',()=>{
  const topWin={
    visualViewport:{scale:1,offsetLeft:0,offsetTop:0,width:390,height:600},
    scrollX:0,scrollY:0,innerWidth:390,innerHeight:600,
    document:{hidden:false,querySelectorAll:()=>[],documentElement:{getBoundingClientRect:()=>({left:0,top:0,width:390,height:600})}},
    addEventListener(){}
  };
  const frame={getBoundingClientRect:()=>({left:50,top:100,width:300,height:200})};
  const seen=[];
  const candidate=fakeMedia('VIDEO',{left:20,top:30,width:200,height:100},{w:1280,h:720},{objectFit:'contain'});
  candidate.dispatchEvent=e=>seen.push(e);
  const loaded=load('cn1.glkvm.cn',{
    candidates:[candidate],innerWidth:300,innerHeight:200,top:topWin,frameElement:frame,
    getComputedStyle:el=>el.style||{}
  });
  const r=loaded.reports[0];
  assert.equal(r.ready,true);
  approx(r.bounds.x,(50+31.1111)/390,1e-3);
  approx(r.bounds.y,130/600,1e-3);
  approx(r.bounds.width,177.7778/390,1e-3);
  approx(r.bounds.height,100/600,1e-3);
  assert.equal(r.source.width,1280);
  const id=loaded.reports[0].id;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(seen.length,0);
  loaded.g.touchInput(id,{op:'down',button:0});
  const ms=mouseEvents(seen);
  assert.deepEqual(ms.map(e=>e.type),['mousemove','mousedown']);
  approx(ms[0].clientX,145,1e-3);approx(ms[0].clientY,129,1e-3);
});
test('cross-origin iframe bridge stays inactive without untrusted messaging',()=>{
  const loaded=load('cn1.glkvm.cn',{top:{},frameElement:null});
  assert.equal(loaded.reports.length,0);
  assert.equal(loaded.g.touchInput,undefined);
});
test('active console hides only matching small codec fps footer and restores on loss',()=>{
  const good=fakeFooter({left:20,top:560,width:350,height:24},'Direct H.264  ·  45fps');
  const big=fakeFooter({left:20,top:400,width:350,height:180},'Direct H.264 30 fps details');
  const topBar=fakeFooter({left:20,top:10,width:350,height:24},'Direct H.264 30 fps');
  const dialog=fakeFooter({left:60,top:250,width:260,height:140},'Direct H.264 30 fps');
  const form=fakeFooter({left:20,top:560,width:350,height:24},'Direct H.264 45fps',
    {closest:sel=>sel.includes('form')?{}:null});
  const button=fakeFooter({left:20,top:560,width:350,height:24},'Direct H.264 45fps',
    {querySelector:sel=>sel.includes('dialog')?{}:null});
  const loaded=load('cn1.glkvm.cn',{footers:[big,topBar,dialog,form,button,good],getComputedStyle:el=>el.style||{}});
  assert.equal(good.style.display,'none');
  assert.equal(big.style.display,'block');
  assert.equal(topBar.style.display,'block');
  assert.equal(dialog.style.display,'block');
  assert.equal(form.style.display,'block');
  assert.equal(button.style.display,'block');
  loaded.g.document.hidden=true;
  loaded.listeners.visibilitychange();
  assert.equal(loaded.reports.at(-1).ready,false);
  assert.equal(good.style.display,'block');
  const untouched=fakeFooter({left:20,top:560,width:350,height:24},'Direct H.264 30 fps');
  const empty=load('cn1.glkvm.cn',{candidates:[],footers:[untouched],getComputedStyle:el=>el.style||{}});
  assert.equal(empty.reports.at(-1).ready,false);
  assert.equal(untouched.style.display,'block');
});
test('moving same-origin iframe recomputes projection with borders on scan and before dispatch',()=>{
  const viewport={scale:1,offsetLeft:0,offsetTop:0,width:390,height:600};
  const topWin={
    visualViewport:viewport,scrollX:0,scrollY:0,innerWidth:390,innerHeight:600,
    document:{hidden:false,querySelectorAll:()=>[],documentElement:{getBoundingClientRect:()=>({left:0,top:0,width:390,height:600})}},
    addEventListener(){}
  };
  const rect={left:50,top:100,width:304,height:204};
  const frame={style:{borderLeftWidth:'2px',borderTopWidth:'2px',borderRightWidth:'2px',borderBottomWidth:'2px'},
    clientWidth:300,clientHeight:200,getBoundingClientRect:()=>({...rect})};
  const seen=[];
  const candidate=fakeMedia('VIDEO',{left:0,top:0,width:300,height:200},{w:600,h:400},{objectFit:'contain'});
  candidate.dispatchEvent=e=>seen.push(e);
  const loaded=load('cn1.glkvm.cn',{
    candidates:[candidate],innerWidth:300,innerHeight:200,top:topWin,frameElement:frame,
    visualViewport:viewport,getComputedStyle:el=>el.style||{}
  });
  const r0=loaded.reports[0];
  assert.equal(r0.ready,true);
  approx(r0.bounds.x,52/390,1e-3);approx(r0.bounds.y,102/600,1e-3);
  approx(r0.bounds.width,300/390,1e-3);approx(r0.bounds.height,200/600,1e-3);
  const id=r0.id;
  rect.left=20;rect.top=30;
  loaded.vpListeners.resize();
  const r1=loaded.reports.at(-1);
  approx(r1.bounds.x,22/390,1e-3);approx(r1.bounds.y,32/600,1e-3);
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(seen.length,0);
  loaded.g.touchInput(id,{op:'down',button:0});
  let ms=mouseEvents(seen);
  approx(ms[0].clientX,173,1e-3);approx(ms[0].clientY,199,1e-3);
  loaded.g.touchInput(id,{op:'up'});
  seen.length=0;
  rect.left=100;rect.top=150;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(seen.length,0);
  assert.equal(loaded.reports.at(-1).ready,true);
  approx(loaded.reports.at(-1).bounds.x,102/390,1e-3);
  approx(loaded.reports.at(-1).bounds.y,152/600,1e-3);
  loaded.g.touchInput(id,{op:'down',button:0});
  ms=mouseEvents(seen);
  approx(ms[0].clientX,93,1e-3);approx(ms[0].clientY,148,1e-3);
  loaded.g.touchInput(id,{op:'up'});
});
test('partially clipped iframe intersects top viewport, maps clipped input, and reports loss when offscreen or hidden',()=>{
  const topWin={
    visualViewport:{scale:1,offsetLeft:0,offsetTop:0,width:390,height:600},
    scrollX:0,scrollY:0,innerWidth:390,innerHeight:600,
    document:{hidden:false,querySelectorAll:()=>[],documentElement:{getBoundingClientRect:()=>({left:0,top:0,width:390,height:600})}},
    addEventListener(){}
  };
  const rect={left:200,top:500,width:300,height:200};
  const frame={clientWidth:300,clientHeight:200,getBoundingClientRect:()=>({...rect})};
  const seen=[];
  const candidate=fakeMedia('VIDEO',{left:0,top:0,width:300,height:200},{w:600,h:400},{objectFit:'contain'});
  candidate.dispatchEvent=e=>seen.push(e);
  const loaded=load('cn1.glkvm.cn',{
    candidates:[candidate],innerWidth:300,innerHeight:200,top:topWin,frameElement:frame,
    getComputedStyle:el=>el.style||{}
  });
  const id=loaded.reports[0].id;
  const r=loaded.reports[0];
  approx(r.bounds.x,200/390,1e-3);approx(r.bounds.y,500/600,1e-3);
  approx(r.bounds.width,190/390,1e-3);approx(r.bounds.height,100/600,1e-3);
  approx(r.full.width,300/390,1e-3);approx(r.full.height,200/600,1e-3);
  loaded.g.touchInput(id,{op:'preview',x:0.2,y:0.2});
  loaded.g.touchInput(id,{op:'down',button:0});
  let ms=mouseEvents(seen);
  approx(ms[0].clientX,0,1e-3);approx(ms[0].clientY,0,1e-3);
  loaded.g.touchInput(id,{op:'up'});
  seen.length=0;
  loaded.g.touchInput(id,{op:'preview',x:1,y:1});
  loaded.g.touchInput(id,{op:'down',button:0});
  ms=mouseEvents(seen);
  approx(ms[0].clientX,189,1e-3);approx(ms[0].clientY,99,1e-3);
  loaded.g.touchInput(id,{op:'up'});
  rect.left=-400;rect.top=700;
  loaded.vpListeners.resize();
  assert.equal(loaded.reports.at(-1).ready,false);
  const before=seen.length;
  loaded.g.touchInput(id,{op:'down',button:0});
  assert.equal(seen.length,before);
  rect.left=20;rect.top=30;
  loaded.vpListeners.resize();
  assert.equal(loaded.reports.at(-1).ready,true);
  frame.hidden=true;
  loaded.vpListeners.resize();
  assert.equal(loaded.reports.at(-1).ready,false);
});
test('nested iframe bridge stays inactive instead of projecting against wrong parent',()=>{
  const topWin={document:{hidden:false,querySelectorAll:()=>[],documentElement:{}},addEventListener(){}};
  const parent={};
  const frame={clientWidth:300,clientHeight:200,getBoundingClientRect:()=>({left:0,top:0,width:300,height:200})};
  const loaded=load('cn1.glkvm.cn',{top:topWin,parent,frameElement:frame});
  assert.equal(loaded.reports.length,0);
  assert.equal(loaded.g.touchInput,undefined);
});
test('footer probing is throttled and hiding immediately remeasures changed layout',()=>{
  let probes=0;
  const strip=fakeFooter({left:20,top:560,width:350,height:24},'Direct H.264 45fps');
  Object.defineProperty(strip,'innerText',{get(){probes++;return 'Direct H.264 45fps';}});
  const loaded=load('cn1.glkvm.cn',{footers:[strip],getComputedStyle:el=>el.style||{}});
  assert.equal(strip.style.display,'none');
  assert.equal(probes,1);
  for(let i=0;i<4;i++) loaded.vpListeners.scroll();
  assert.equal(probes,1);
  let noMatchReads=0;
  const notMatch=fakeFooter({left:20,top:560,width:350,height:24},'status bar without codec');
  Object.defineProperty(notMatch,'innerText',{get(){noMatchReads++;return 'status bar without codec';}});
  const plain=load('cn1.glkvm.cn',{footers:[notMatch],getComputedStyle:el=>el.style||{}});
  assert.equal(notMatch.style.display,'block');
  assert.equal(noMatchReads,1);
  for(let i=0;i<6;i++) plain.vpListeners.scroll();
  assert.equal(noMatchReads,1);
  const videoRect={left:20,top:10,width:320,height:400};
  const candidate=fakeMedia('VIDEO',videoRect,{w:1920,h:1080},{objectFit:'contain'});
  const shifting=fakeFooter({left:20,top:560,width:350,height:24},'Direct H.264 45fps');
  const originalSet=shifting.style.setProperty.bind(shifting.style);
  shifting.style.setProperty=(k,v,p)=>{
    originalSet(k,v,p);
    if(k==='display'&&v==='none'){ videoRect.left=40;videoRect.top=20;videoRect.width=160;videoRect.height=200; }
  };
  const measured=load('cn1.glkvm.cn',{candidates:[candidate],footers:[shifting],getComputedStyle:el=>el.style||{}});
  assert.equal(measured.reports.length,2);
  approx(measured.reports[1].bounds.x,40/390,1e-3);
  approx(measured.reports[0].bounds.x,20/390,1e-3);
});
test('HID route opens same-origin socket after live stream, pings, and sends signed mouse JSON once',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true});
  assert.equal(loaded.sockets.length,1);
  const socket=loaded.firstSocket();
  assert.equal(socket.url,'wss://cn1.glkvm.cn/api/ws?stream=false');
  assert.ok(loaded.reports.some(r=>r.hidStatus==='connecting'));
  socket.onopen();
  assert.equal(socket.sent.length,1);
  assert.deepEqual(JSON.parse(socket.sent[0]),{event_type:'ping',event:{}});
  const timer=loaded.timers.at(-1);
  assert.equal(timer.ms,2500);
  assert.equal(timer.cleared,false);
  socket.onmessage({data:JSON.stringify({event_type:'pong'})});
  assert.equal(timer.cleared,true);
  assert.equal(loaded.reports.at(-1).hidStatus,'connected');
  const id=loaded.reports.find(r=>r.ready).id;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(socket.sent.length,1);
  assert.equal(loaded.out.length,0);
  loaded.g.touchInput(id,{op:'point',x:180/390,y:210/600});
  let last=JSON.parse(socket.sent.at(-1));
  assert.equal(last.event_type,'mouse_move');
  assert.deepEqual(last.event,{to:{x:0,y:0}});
  const beforeDown=socket.sent.length;
  loaded.g.touchInput(id,{op:'down',button:0});
  const downMsgs=socket.sent.slice(beforeDown).map(s=>JSON.parse(s));
  assert.deepEqual(downMsgs.map(m=>m.event_type),['mouse_move','mouse_button']);
  assert.deepEqual(downMsgs[1].event,{button:'left',state:true});
  loaded.g.touchInput(id,{op:'move',x:40,y:-60});
  last=JSON.parse(socket.sent.at(-1));
  assert.equal(last.event_type,'mouse_move');
  assert.ok(last.event.to.x>0 && last.event.to.x<=32767);
  assert.ok(last.event.to.y<0 && last.event.to.y>=-32768);
  const beforeUp=socket.sent.length;
  loaded.g.touchInput(id,{op:'up'});
  const upMsgs=socket.sent.slice(beforeUp).map(s=>JSON.parse(s));
  assert.deepEqual(upMsgs,[{event_type:'mouse_button',event:{button:'left',state:false}}]);
  loaded.g.touchInput(id,{op:'down',button:2});
  loaded.g.touchInput(id,{op:'up'});
  assert.equal(JSON.parse(socket.sent.find(s=>s.includes('"right"'))).event.button,'right');
  loaded.g.touchInput(id,{op:'down',button:1});
  loaded.g.touchInput(id,{op:'up'});
  assert.equal(JSON.parse(socket.sent.find(s=>s.includes('"middle"'))).event.button,'middle');
  const beforeWheel=socket.sent.length;
  loaded.g.touchInput(id,{op:'wheel',y:240});
  const wheelMsgs=socket.sent.slice(beforeWheel).map(s=>JSON.parse(s));
  assert.deepEqual(wheelMsgs.map(m=>m.event_type),['mouse_move','mouse_wheel']);
  assert.deepEqual(wheelMsgs[1].event,{delta:[{x:0,y:2}],squash:true});
  loaded.g.touchInput(id,{op:'wheel',y:-60});
  assert.deepEqual(JSON.parse(socket.sent.at(-1)).event,{delta:[{x:0,y:-1}],squash:true});
  const beforeHorizontalWheel=socket.sent.length;
  loaded.g.touchInput(id,{op:'wheel',x:240,y:-120});
  const horizontalMsgs=socket.sent.slice(beforeHorizontalWheel).map(s=>JSON.parse(s));
  assert.deepEqual(horizontalMsgs.map(m=>m.event_type),['mouse_move','mouse_wheel']);
  assert.deepEqual(horizontalMsgs[1].event,{delta:[{x:2,y:-1}],squash:true});
  const beforeZeroWheel=socket.sent.length;
  loaded.g.touchInput(id,{op:'wheel',x:30,y:30});
  assert.equal(socket.sent.length,beforeZeroWheel);
  assert.equal(loaded.out.length,0);
  assert.equal(loaded.reports.filter(r=>r.ready===true).length,1);
});
test('HID route accepts loop confirmation and maps zoomed clipped points from full stream rect',()=>{
  const vp={scale:2,offsetLeft:50,offsetTop:150,width:300,height:200};
  const loaded=load('cn1.glkvm.cn',{allowHID:true,visualViewport:vp});
  const socket=loaded.firstSocket();
  socket.onopen();
  socket.onmessage({data:JSON.stringify({event_type:'loop'})});
  assert.equal(loaded.reports.at(-1).hidStatus,'connected');
  const id=loaded.reports.find(r=>r.ready).id;
  loaded.g.touchInput(id,{op:'point',x:1,y:1});
  const msg=JSON.parse(socket.sent.at(-1));
  assert.equal(msg.event_type,'mouse_move');
  const expectedX=Math.round(((339-20)/320)*65535)-32768;
  const expectedY=Math.round(((299-120)/180)*65535)-32768;
  assert.deepEqual(msg.event,{to:{x:expectedX,y:expectedY}});
  assert.equal(loaded.out.length,0);
});
test('HID handshake timeout falls back to DOM once without reconnect loop',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true});
  const socket=loaded.firstSocket();
  socket.onopen();
  const timer=loaded.timers.at(-1);
  timer.fn();
  assert.equal(loaded.reports.at(-1).hidStatus,'timeout');
  assert.equal(socket.closed,true);
  loaded.send('down',0,0,0);
  loaded.send('up');
  assert.deepEqual(mouseEvents(loaded.out).map(e=>e.type),['mousemove','mousedown','mouseup']);
  loaded.listeners.scroll();
  loaded.listeners.resize();
  assert.equal(loaded.sockets.length,1);
  assert.ok(loaded.reports.some(r=>r.ready===true));
});
test('HID socket closure releases remote button and key and returns to legacy DOM events',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true});
  const socket=loaded.firstSocket();
  socket.onopen();
  socket.onmessage({data:JSON.stringify({event_type:'pong'})});
  const id=loaded.reports.find(r=>r.ready).id;
  loaded.g.touchInput(id,{op:'down',button:0});
  loaded.g.touchInput(id,{op:'keyDown',button:6});
  assert.ok(socket.sent.some(s=>s.includes('"left"')));
  assert.ok(socket.sent.some(s=>s.includes('"KeyC"')));
  socket.onclose();
  assert.equal(loaded.reports.at(-1).hidStatus,'closed');
  assert.equal(mouseEvents(loaded.out).at(-1).type,'mouseup');
  assert.deepEqual(loaded.out.filter(e=>e.type==='keyup').map(e=>e.code),['KeyC']);
  const before=loaded.out.length;
  loaded.send('down',0,0,0); loaded.send('up');
  assert.deepEqual(mouseEvents(loaded.out.slice(before)).map(e=>e.type),['mousemove','mousedown','mouseup']);
  assert.equal(loaded.sockets.length,1);
});
test('DOM held gesture remains on DOM route while HID socket becomes ready',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true});
  const socket=loaded.firstSocket();
  loaded.send('down',0,0,0);
  socket.onopen();
  socket.onmessage({data:JSON.stringify({event_type:'pong'})});
  assert.ok(loaded.reports.some(r=>r.hidStatus==='connected'));
  const before=socket.sent.length;
  const outBefore=loaded.out.length;
  loaded.send('move',10,10);
  loaded.send('up');
  assert.equal(socket.sent.length,before);
  assert.deepEqual(mouseEvents(loaded.out.slice(outBefore)).map(e=>e.type),['mousemove','mouseup']);
  const outAfter=loaded.out.length;
  loaded.send('down',0,0,0);
  loaded.send('up');
  assert.equal(loaded.out.length,outAfter);
  assert.ok(socket.sent.slice(before).some(s=>s.includes('"mouse_button"')));
});
test('HID socket stays closed for practice, cloud landing and missing stream',()=>{
  const practice=load('practice',{protocol:'file:',pathname:'/practice.html',allowHID:false});
  assert.equal(practice.sockets.length,0);
  assert.ok(practice.reports.some(r=>r.ready===true || r.ready===false));
  const cloud=load('glkvm.cn',{allowHID:false,webSocket:true});
  assert.equal(cloud.sockets.length,0);
  const empty=load('cn1.glkvm.cn',{allowHID:true,candidates:[]});
  assert.equal(empty.sockets.length,0);
  const delayed=load('cn1.glkvm.cn',{allowHID:true,candidates:[]});
  const candidate=fakeMedia('VIDEO',{left:20,top:10,width:320,height:400},{w:1920,h:1080},{objectFit:'contain'});
  delayed.g.document.querySelectorAll=sel=>sel==='footer,div,section,p,span,aside'?[]:[candidate];
  delayed.listeners.scroll();
  assert.equal(delayed.sockets.length,1);
  const wrong=load('cn1.glkvm.cn',{webSocket:true});
  assert.equal(wrong.sockets.length,0);
  const otherOrigin=load('cn1.glkvm.cn',{allowHID:true,hidOrigin:'https://desk.glkvm.cn'});
  assert.equal(otherOrigin.sockets.length,0);
});
test('HID prefixed device frame uses relative directory socket then root fallback',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true,pathname:'/relay/devices/abc/index.html'});
  assert.equal(loaded.sockets.length,1);
  const first=loaded.firstSocket();
  assert.equal(first.url,'wss://cn1.glkvm.cn/relay/devices/abc/api/ws?stream=false');
  first.onerror();
  assert.equal(loaded.reports.at(-1).hidStatus,'error');
  const fallback=loaded.timers.at(-1);
  assert.equal(fallback.ms,0);
  fallback.fn();
  assert.equal(loaded.sockets.length,2);
  const root=loaded.sockets[1];
  assert.equal(root.url,'wss://cn1.glkvm.cn/api/ws?stream=false');
  root.onopen();
  root.onmessage({data:JSON.stringify({event_type:'loop'})});
  assert.equal(loaded.reports.at(-1).hidStatus,'connected');
  const id=loaded.reports.find(r=>r.ready).id;
  loaded.g.touchInput(id,{op:'keys',codes:['ControlLeft','KeyC']});
  const keyMsgs=root.sent.map(s=>JSON.parse(s)).filter(m=>m.event_type==='key');
  assert.deepEqual(keyMsgs.map(m=>m.event.key),['ControlLeft','KeyC','KeyC','ControlLeft']);
  assert.deepEqual(keyMsgs.map(m=>m.event.state),[true,true,false,false]);
  assert.ok(keyMsgs.every(m=>m.event.finish===false));
  assert.equal(loaded.out.length,0);
  root.onclose();
  assert.equal(loaded.reports.at(-1).hidStatus,'closed');
  const reconnect=loaded.timers.at(-1);
  assert.equal(reconnect.ms,1200);
  reconnect.fn();
  assert.equal(loaded.sockets.at(-1).url,'wss://cn1.glkvm.cn/api/ws?stream=false');
  const trailing=load('cn1.glkvm.cn',{allowHID:true,pathname:'/relay/devices/abc/'});
  assert.equal(trailing.firstSocket().url,'wss://cn1.glkvm.cn/relay/devices/abc/api/ws?stream=false');
  const rootOnly=load('cn1.glkvm.cn',{allowHID:true,pathname:'/'});
  assert.equal(rootOnly.firstSocket().url,'wss://cn1.glkvm.cn/api/ws?stream=false');
});
test('function page and system typing preserve keypad codes and release each chord',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true});
  const socket=loaded.firstSocket();
  socket.onopen();
  socket.onmessage({data:JSON.stringify({event_type:'pong'})});
  const id=loaded.reports.find(r=>r.ready).id;
  const chords=[['ControlLeft','F12'],['NumpadAdd'],['NumpadEnter'],['ArrowUp'],
    ['ShiftLeft','Equal'],['Slash'],['Backspace'],['Enter']];
  for (const codes of chords) loaded.g.touchInput(id,{op:'keys',codes});
  const keys=socket.sent.map(s=>JSON.parse(s)).filter(m=>m.event_type==='key');
  assert.deepEqual(keys.map(m=>[m.event.key,m.event.state]),chords.flatMap(codes=>[
    ...codes.map(key=>[key,true]), ...codes.slice().reverse().map(key=>[key,false])
  ]));
});
test('HID socket survives native cursor mode, routes Main keyboard and direct-touch sequence, and closes on pagehide',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true});
  const socket=loaded.firstSocket();
  socket.onopen();
  socket.onmessage({data:JSON.stringify({event_type:'pong'})});
  const id=loaded.reports.find(r=>r.ready).id;
  loaded.g.touchInput(id,{op:'keys',codes:['ControlLeft','KeyC']});
  let keyMsgs=socket.sent.map(s=>JSON.parse(s)).filter(m=>m.event_type==='key');
  assert.deepEqual(keyMsgs.map(m=>[m.event.key,m.event.state,m.event.finish]),[
    ['ControlLeft',true,false],['KeyC',true,false],['KeyC',false,false],['ControlLeft',false,false]
  ]);
  assert.equal(loaded.out.length,0);
  const beforeKeys=keyMsgs.length;
  loaded.g.touchInput(id,{op:'keyDown',button:224});
  loaded.g.touchInput(id,{op:'keyDown',button:224});
  loaded.g.touchInput(id,{op:'keyDown',button:6});
  loaded.g.touchInput(id,{op:'keyUp',button:6});
  loaded.g.touchInput(id,{op:'keyUp',button:224});
  keyMsgs=socket.sent.map(s=>JSON.parse(s)).filter(m=>m.event_type==='key').slice(beforeKeys);
  assert.deepEqual(keyMsgs.map(m=>[m.event.key,m.event.state,m.event.finish]),[
    ['ControlLeft',true,false],['KeyC',true,false],['KeyC',false,false],['ControlLeft',false,false]
  ]);
  assert.equal(loaded.out.length,0);
  const beforeChord = socket.sent.length;
  loaded.g.touchInput(id,{op:'point',x:0.5,y:0.5});
  loaded.g.touchInput(id,{op:'keyDown',button:224});
  loaded.g.touchInput(id,{op:'wheel',y:120});
  loaded.g.touchInput(id,{op:'keyUp',button:224});
  const chord = socket.sent.slice(beforeChord).map(s=>JSON.parse(s));
  assert.deepEqual(chord.map(m=>m.event_type),['mouse_move','key','mouse_move','mouse_wheel','key']);
  assert.equal(chord[1].event.key,'ControlLeft');
  assert.equal(chord[1].event.state,true);
  assert.deepEqual(chord[3].event,{delta:[{x:0,y:1}],squash:true});
  assert.equal(chord[4].event.key,'ControlLeft');
  assert.equal(chord[4].event.state,false);
  assert.equal(loaded.out.length,0);
  loaded.g.touchInput(id,{op:'native'});
  loaded.g.touchInput(id,{op:'show'});
  assert.equal(socket.closed,false);
  assert.equal(loaded.reports.at(-1).hidStatus,'connected');
  const sentBefore=socket.sent.length;
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(socket.sent.length,sentBefore);
  loaded.g.touchInput(id,{op:'point',x:0.5,y:0.5});
  let last=JSON.parse(socket.sent.at(-1));
  assert.equal(last.event_type,'mouse_move');
  const beforeDown=socket.sent.length;
  loaded.g.touchInput(id,{op:'down',button:0});
  const down=socket.sent.slice(beforeDown).map(s=>JSON.parse(s));
  assert.deepEqual(down.map(m=>m.event_type),['mouse_move','mouse_button']);
  loaded.g.touchInput(id,{op:'up'});
  assert.equal(JSON.parse(socket.sent.at(-1)).event_type,'mouse_button');
  assert.equal(JSON.parse(socket.sent.at(-1)).event.state,false);
  assert.equal(loaded.out.length,0);
  loaded.g.touchInput(id,{op:'keyDown',button:6});
  const beforeHide=socket.sent.length;
  const again=load('cn1.glkvm.cn',{allowHID:true});
  const sock2=again.firstSocket();
  sock2.onopen();
  sock2.onmessage({data:JSON.stringify({event_type:'pong'})});
  const id2=again.reports.find(r=>r.ready).id;
  again.g.touchInput(id2,{op:'keyDown',button:6});
  const hideSent=sock2.sent.length;
  again.listeners.pagehide();
  assert.equal(sock2.closed,true);
  const releases=sock2.sent.slice(hideSent).map(s=>JSON.parse(s));
  assert.deepEqual(releases,[{event_type:'key',event:{key:'KeyC',state:false,finish:false}}]);
  assert.equal(again.out.length,0);
  loaded.g.touchInput(id,{op:'keyUp',button:6});
  assert.ok(socket.sent.length>beforeHide);
});
test('HID keepalive sends periodic ping and times out when pong is missed',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true});
  const socket=loaded.firstSocket();
  socket.onopen();
  socket.onmessage({data:JSON.stringify({event_type:'pong'})});
  const keepalive=loaded.timers.at(-1);
  assert.equal(keepalive.ms,5000);
  const sentBefore=socket.sent.length;
  keepalive.fn();
  assert.equal(socket.sent.length,sentBefore+1);
  assert.deepEqual(JSON.parse(socket.sent.at(-1)),{event_type:'ping',event:{}});
  const pongTimer=loaded.timers.at(-2);
  assert.equal(pongTimer.ms,4000);
  socket.onmessage({data:JSON.stringify({event_type:'pong'})});
  assert.equal(pongTimer.cleared,true);
  const nextKeepalive=loaded.timers.at(-1);
  nextKeepalive.fn();
  const missTimer=loaded.timers.at(-2);
  assert.equal(missTimer.ms,4000);
  missTimer.fn();
  assert.equal(loaded.reports.at(-1).hidStatus,'timeout');
});
test('DOM route keeps native, show, preview, point, down, up working without a socket',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true,hidOrigin:'https://other.example'});
  assert.equal(loaded.sockets.length,0);
  const id=loaded.reports.find(r=>r.ready).id;
  loaded.g.touchInput(id,{op:'native'});
  loaded.g.touchInput(id,{op:'show'});
  loaded.g.touchInput(id,{op:'preview',x:0.5,y:0.5});
  assert.equal(loaded.out.length,0);
  loaded.g.touchInput(id,{op:'point',x:0.5,y:0.5});
  assert.equal(mouseEvents(loaded.out).at(-1).type,'mousemove');
  loaded.g.touchInput(id,{op:'down',button:0});
  loaded.g.touchInput(id,{op:'up'});
  assert.deepEqual(mouseEvents(loaded.out).map(e=>e.type),
    ['mousemove','mousemove','mousedown','mouseup']);
  assert.equal(loaded.arrow.style.display,'none');
});
test('HID trusted page without WebSocket reports unavailable and keeps DOM fallback',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true,webSocket:null});
  assert.equal(loaded.sockets.length,0);
  assert.equal(loaded.reports.at(-1).hidStatus,'unavailable');
  const id=loaded.reports.find(r=>r.ready).id;
  loaded.g.touchInput(id,{op:'keys',codes:['ControlLeft','KeyC']});
  assert.deepEqual(loaded.out.map(e=>e.code),['ControlLeft','KeyC','KeyC','ControlLeft']);
  const before=loaded.out.length;
  loaded.g.touchInput(id,{op:'keyDown',button:6});
  loaded.g.touchInput(id,{op:'keyUp',button:6});
  assert.deepEqual(loaded.out.slice(before).map(e=>e.code),['KeyC','KeyC']);
});
test('HID blur releases held button and key without closing healthy socket',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true});
  const socket=loaded.firstSocket();
  socket.onopen();
  socket.onmessage({data:JSON.stringify({event_type:'pong'})});
  const id=loaded.reports.find(r=>r.ready).id;
  loaded.g.touchInput(id,{op:'down',button:0});
  loaded.g.touchInput(id,{op:'keyDown',button:6});
  const before=JSON.parse(JSON.stringify(socket.sent)).length;
  loaded.listeners.blur();
  const released=socket.sent.slice(before).map(s=>JSON.parse(s));
  assert.deepEqual(released.map(m=>m.event_type).sort(),['key','mouse_button']);
  assert.deepEqual(released.find(m=>m.event_type==='key').event,{key:'KeyC',state:false,finish:false});
  assert.deepEqual(released.find(m=>m.event_type==='mouse_button').event,{button:'left',state:false});
  assert.equal(socket.closed,false);
  assert.equal(loaded.reports.at(-1).hidStatus,'connected');
  const sent=socket.sent.length;
  loaded.g.touchInput(id,{op:'up'});
  loaded.g.touchInput(id,{op:'keyUp',button:6});
  assert.equal(socket.sent.length,sent);
  assert.equal(loaded.out.length,0);
});
test('HID failed handshake retries a bounded number of times after page recovery',()=>{
  const loaded=load('cn1.glkvm.cn',{allowHID:true});
  const first=loaded.firstSocket();
  first.onopen();
  loaded.timers.at(-1).fn();
  assert.equal(first.closed,true);
  for (let i=0;i<3;i++){
    const retry=loaded.timers.at(-1);
    assert.ok(retry && retry.ms>=1200);
    retry.fn();
    const next=loaded.sockets.at(-1);
    assert.ok(next && next!==first);
    next.onopen();
    loaded.timers.at(-1).fn();
    assert.equal(next.closed,true);
  }
  assert.equal(loaded.sockets.length,4);
  loaded.listeners.scroll();
  assert.equal(loaded.sockets.length,4);
  loaded.g.document.hidden=true;
  loaded.listeners.visibilitychange();
  loaded.g.document.hidden=false;
  loaded.listeners.visibilitychange();
  assert.ok(loaded.sockets.length>=5);
});

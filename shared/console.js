function installConsole(approvedURL, practice, installBridge, native) {
  'use strict';
  // No Java objects are exposed to the page. A navigation between the native
  // allowlist check and evaluateJavascript must never inherit the prior grant.
  if (window !== top || location.href !== approvedURL || location.protocol !== 'https:' ||
      practice !== (location.hostname === 'appassets.androidplatform.net') ||
      document.getElementById('glkvm-touch-ui')) return;

  const host = document.createElement('div');
  host.id = 'glkvm-touch-ui';
  host.style.cssText = 'all:initial;position:fixed;inset:0;pointer-events:none;z-index:2147483647;display:none';
  const root = host.attachShadow({mode:'closed'});
  document.documentElement.appendChild(host);
  const make = (tag, parent, cls, label) => {
    const el = document.createElement(tag);
    if (cls) el.className = cls;
    if (label) el.textContent = label;
    parent.appendChild(el);
    return el;
  };
  const style = make('style',root);
  style.textContent = `
    * {box-sizing:border-box;user-select:none;-webkit-tap-highlight-color:transparent;
       font:500 14px system-ui,sans-serif;color:#fff;letter-spacing:0}
    [hidden] {display:none!important}
    button {border:0;background:#ffffff0d;padding:0;border-radius:11px;min-height:40px;
       display:flex;align-items:center;justify-content:center;gap:7px;pointer-events:auto;touch-action:manipulation}
    button:active,button.active {background:#ffffff35!important}
    svg {width:20px;height:20px;fill:none;stroke:currentColor;stroke-width:1.8;stroke-linejoin:round;stroke-linecap:round}
    .touch {position:absolute;pointer-events:auto;touch-action:none;overflow:hidden}
    .arrow {width:10px;height:16px;position:absolute;pointer-events:none;filter:drop-shadow(0 0 .7px white);
       background:black;clip-path:polygon(0 0,100% 62%,57% 65%,82% 95%,66% 100%,40% 69%,0 90%)}
    .rail {position:absolute;right:8px;top:12px;bottom:12px;display:flex;gap:8px;flex-direction:column;
       justify-content:space-between}
    .rail div {display:flex;gap:8px;flex-direction:column}
    .rail .dock {touch-action:none;align-self:flex-end}
    .rail .dock button {touch-action:none}
    .rail .moving {transition:none;opacity:.82}
    .rail .dock.placed:not(.moving) {transition:transform .16s ease-out}
    @media(prefers-reduced-motion:reduce){.rail .dock {transition:none!important}}
    .rail button,.return {width:42px;height:42px;border-radius:50%;border:1px solid #ffffff2b;
       background:#131720bf;box-shadow:0 2px 7px #0001}
    .return {position:absolute;right:9px;bottom:12px}
    .restore {position:absolute;top:12px;left:8px;gap:6px;border-radius:22px;padding:0 13px;background:#131720bf}
    .external {position:absolute;top:8px;left:8px;z-index:2;border-radius:22px;padding:0 13px;
       background:#131720cc;border:1px solid #ffffff36;font-size:13px}
    .external svg {width:14px;height:14px;order:1}
    .touch:focus {outline:none}
    .panel {position:absolute;right:60px;top:50%;transform:translateY(-50%);width:min(274px,calc(100% - 68px));
       max-height:90%;overflow:auto;pointer-events:auto;padding:12px;
       background:#191d27ee;box-shadow:0 5px 25px #0003;border:1px solid #ffffff24;border-radius:22px}
    header {display:flex;align-items:center;justify-content:space-between;font-size:17px;font-weight:650}
    header button {width:40px;background:none}
    .panel>button,.setting {margin-top:6px;justify-content:flex-start;padding:0 12px;width:100%;gap:12px;min-height:46px}
    .panel .choices {display:flex;gap:6px;align-items:center;margin:7px 0}
    .choices button {flex:1;padding:5px}
    .choices button:first-child {flex:3}
    .panel input[type=text] {background:#ffffff15;border:1px solid #ffffff36;border-radius:10px;padding:10px;width:100%;user-select:text}
    .loupe {position:absolute;border:2px solid white;box-shadow:0 2px 10px #0005;border-radius:50%;
      pointer-events:none;width:110px;height:110px;overflow:hidden;background:black}
    .setting {padding:0 6px;display:flex;align-items:center;gap:8px;white-space:nowrap}
    .setting span {font-size:12px;text-align:right;min-width:42px;font-variant-numeric:tabular-nums;color:#c9ccd5}
    input {min-width:0;width:50%;height:40px;margin:0;accent-color:#ddd;flex:1}
    .info {display:flex;justify-content:space-between;min-height:36px;align-items:center;
       gap:12px;color:#c9ccd5;padding:3px 6px;white-space:nowrap}
    .info span {font-variant-numeric:tabular-nums;white-space:normal;overflow-wrap:anywhere;text-align:right}
    .info span[data-state=connected] {color:#8be5be}
    .info span[data-state=fallback] {color:#ffd397}
    .panel>button.retry {justify-content:center;min-height:42px;background:#ffffff18}
    .panel>button.retry:disabled {opacity:.6}
    .panel p {padding-inline:6px}
    .trim {position:absolute;inset:0;z-index:8;pointer-events:auto;overflow:hidden;touch-action:none}
    .trim-box {position:absolute;border:2px solid white;box-shadow:0 0 0 9999px #05070bc4;pointer-events:none}
    .trim-actions {position:absolute;bottom:10px;left:50%;transform:translateX(-50%);width:min(96%,380px);
       padding:7px;background:#191d27f5;border-radius:17px;display:flex;gap:6px}
    .trim-actions button {flex:1}
    .trim-actions button:last-child {background:#e6eceb;color:#191d27}
    .panel button:disabled {opacity:.35}
    .panel .order-row {display:grid;grid-template-columns:1fr 36px 36px 36px;gap:4px;margin-top:5px}
    .order-row button {font-size:13px;overflow-wrap:anywhere}
    p {color:#b9bfcb;line-height:1.55;font-size:13px;margin:8px 0}
    .pad {position:absolute;display:flex;flex-direction:column;gap:5px;align-items:center;--white:rgba(255,255,255,.74)}
    .pad>div {display:flex;align-items:center;padding:5px;border-radius:26px;background:var(--white);
       border:1px solid #0003;box-shadow:0 3px 12px #0001}
    .pad button {width:44px;height:44px;color:#262932;touch-action:none;font-size:16px;font-weight:650}
    .pad .grip {border:1px solid #0002;width:56px;height:56px;border-radius:20px;
       background:radial-gradient(circle,#474d59 1.5px,transparent 1.7px) center/9px 9px; background-clip:content-box;padding:14px}
    .pad .dismiss {position:absolute;right:-4px;top:-24px;border-radius:50%;background:#3336;
       min-height:0;width:22px;height:22px;color:white}
    .pad svg,.pad path {color:inherit}
    .pad .dismiss svg {width:15px}
    .pad .dismiss::after {content:"";position:absolute;inset:-9px}
    .panel {z-index:4}
    .keyboard {z-index:3}
    .rail {z-index:2}
    .panel header {padding-left:6px}
    .panel>button svg {color:#c7cbd7}
    .panel>button path {color:inherit}
    .panel>button:hover {background:#ffffff16}
    .row.letters button {font-size:16px}
    .pad .buttons button {border:1px solid #0002}
    .pad .wheel {margin-left:4px;width:56px}
    .pad.left-handed>div {flex-direction:row-reverse}
    .pad.left-handed .wheel {margin:0 4px 0 0}
    .pad.left-handed .dismiss {left:-4px;right:auto}
    .keyboard {position:absolute;bottom:0;left:0;right:0;pointer-events:auto;
       background:#202124;padding:0 6px max(5px,env(safe-area-inset-bottom));--gap:4px;
       --height:clamp(30px,4.7vh,52px);max-height:100%;overflow:auto;overscroll-behavior:contain}
    .row,.tabs {display:flex;gap:var(--gap);margin-top:4px;justify-content:center}
    .tabs button {flex:1;min-width:0;white-space:nowrap;font-size:clamp(12px,3.5vw,14px);background:none;color:#bbb}
    .tabs button.active {background:none!important;color:white;box-shadow:inset 0 -2px #b4bafa;border-radius:0}
    .tabs button:last-child {flex:0 0 40px}
    .row button {border-radius:6px;flex:1;min-width:0;position:relative;background:#393b40;touch-action:pan-y;
       min-height:var(--height);font-size:clamp(12px,3.3vw,16px)}
    .row.letters button {flex:0 0 calc((100% - 36px)/10)}
    .row small {position:absolute;right:4px;top:1px;font-size:10px;color:#ccc}
    .row.symbols button {font:600 19px ui-monospace,monospace}
    .row.symbols small {top:2px;right:6px;font-size:13px}
    .row button.preview {background:#d2d6e4!important;color:#111}
    .row button.preview small {color:#424750}
    .row .space {flex:2.5}
    .keyboard .tabs {background:#202124;position:sticky;top:0;z-index:1}
    .keyboard[data-rows="5"] .row button {min-height:calc((var(--height)*6 + 4px)/5)}
    @media (orientation:portrait) and (max-height:610px){
      .rail div:not(.dock) {flex-direction:row-reverse}
      .rail div.dock {flex-direction:row-reverse}
    }
    .row button.active {color:#111;background:#d2d6e4!important}
    @media (max-height:500px) and (orientation:landscape) {
      .keyboard {width:min(66%,530px);left:0;--height:30px}
      .row {margin-top:3px}
      .rail div {flex-direction:row-reverse}
      .panel {max-height:calc(100% - 115px)}
    }`;

  const icons = {
    mouse:'M6 8a6 6 0 0 1 12 0v8a6 6 0 0 1-12 0z M6 10h12 M12 2v8',
    lock:'M5 10h14v11H5z M8 10V7a4 4 0 0 1 8 0v3',
    unlock:'M3 10h13v11H3z M12 10V7a4 4 0 0 1 8 0v1',
    keyboard:'M2 5h20v14H2z M6 9h.2 M10 9h.2 M14 9h.2 M18 9h.2 M6 12h.2 M10 12h.2 M14 12h.2 M18 12h.2 M8 15h8',
    screen:'M2 4h20v13H2z M12 17v4 M8 21h8',
    status:'M2 8q10-9 20 0 M5 12q7-6 14 0 M9 16q3-3 6 0 M12 20v.2',
    more:'M5 12v.2 M12 12v.2 M19 12v.2',
    close:'M5 5l14 14 M19 5L5 19', down:'M5 9l7 7 7-7', up:'M5 15l7-7 7 7',
    wheel:'M6 8a6 6 0 0 1 12 0v8a6 6 0 0 1-12 0z M10 9h4 M10 12h4 M10 15h4',
    center:'M12 2v5 M12 17v5 M2 12h5 M17 12h5 M12 4a8 8 0 1 1-.01 0',
    settings:'M3 7h4 M11 7h10 M3 17h10 M17 17h4 M7 5h4v4H7z M13 15h4v4h-4z',
    retry:'M20 11a8 8 0 1 0-2 7 M20 5v6h-6',
    page:'M2 4h20v16H2z M2 9h20', help:'M12 2a10 10 0 1 1-.01 0 M9 9a3 3 0 1 1 4 3l-1 2 M12 17v.2'
  };
  function icon(el, name) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg','svg');
    svg.setAttribute('viewBox','0 0 24 24');
    const path = document.createElementNS(svg.namespaceURI,'path');
    path.setAttribute('d',icons[name]);
    if (name === 'more') path.style.strokeWidth = '4';
    svg.appendChild(path);
    el.prepend(svg);
  }
  function button(parent, title, fn, symbol, visible = false) {
    const b = make('button',parent,null,!symbol || visible ? title : null);
    b.type = 'button';
    b.setAttribute('aria-label',title);
    if (symbol) icon(b,symbol);
    if (fn) b.addEventListener('click',fn);
    return b;
  }
  function changeIcon(b, name, label) {
    b.replaceChildren();
    b.setAttribute('aria-label',label);
    icon(b,name);
  }
  const clamp = (n, min, max) => Math.max(min,Math.min(max,n));
  let id, bounds, resolution, channel, direct = true, protect = true, locked = false, raw = false;
  let reported,trim,editor;
  function closeTrim(clear=false){
    editor?.remove();editor=null;
    if(clear)trim=null;
    bounds=trim||reported;
    if(bounds)moveOverlay(x,y);
  }
  function beginTrim(){
    if(!reported||locked||editor)return;
    panel.hidden=true;hidePad();cancelGesture();layout();
    const view=editor=make('div',root,'trim'),box=make('div',view,'trim-box');
    const actions=make('div',view,'trim-actions');
    let draft=trim||reported,origin;
    const draw=()=>Object.assign(box.style,{left:draft.x*100+'%',top:draft.y*100+'%',
      width:draft.width*100+'%',height:draft.height*100+'%'});
    const snap=(value,size,min,max)=>value<=min*size+12?min:value>=max*size-12?max:value/size;
    const position=e=>({x:snap(e.clientX,innerWidth,reported.x,reported.x+reported.width),
      y:snap(e.clientY,innerHeight,reported.y,reported.y+reported.height)});
    draw();
    button(actions,'取消',()=>closeTrim());
    button(actions,'恢复自动',()=>closeTrim(true));
    const apply=button(actions,'应用',()=>{if(!origin){trim=draft;closeTrim();}});
    view.onpointerdown=e=>{
      if(origin||actions.contains(e.target)||palm(e))return;
      origin={...position(e),id:e.pointerId};
      view.setPointerCapture(e.pointerId);
      apply.disabled=true;
    };
    view.onpointermove=e=>{
      if(origin?.id!==e.pointerId)return;
      const p=position(e);
      draft={x:Math.min(origin.x,p.x),y:Math.min(origin.y,p.y),width:Math.abs(origin.x-p.x),height:Math.abs(origin.y-p.y)};
      draw();
    };
    view.onpointerup=e=>{
      if(origin?.id!==e.pointerId)return;
      view.onpointermove(e);origin=null;
      apply.disabled=draft.width*innerWidth<24||draft.height*innerHeight<24;
    };
    view.onpointercancel=()=>closeTrim();
  }
  addEventListener('resize',()=>{if(trim||editor)closeTrim(true);});
  let x = .5, y = .5, gain = 1, sessionReady = false;
  let pointerDirty=false;
  const send = (op, payload) => {
    if(!id) return;
    if(op==='point') pointerDirty=false;
    if(pointerDirty && (op==='down' || op==='wheel')) {
      pointerDirty=false;
      window.touchInput(id,{op:'preview',x,y});
    }
    window.touchInput(id, {op, ...payload});
  };
  const touch = make('div',root,'touch');
  const arrow = make('div',touch,'arrow');
  const rail = make('div',root,'rail');
  const topTools = make('div',rail,'dock'), bottomTools = make('div',rail);
  // Keep tool taps inside the shadow tree. Only the bridge should dispatch
  // synthetic mouse and keyboard events to the remote desktop.
  for (const event of ['pointerdown','pointerup','pointermove','touchstart','touchend','touchmove',
    'click','dblclick','mousedown','mouseup','mousemove','contextmenu','wheel']) {
    root.addEventListener(event,e=>e.stopPropagation());
  }
  const panel = make('div',root,'panel');
  const keyboard = make('div',root,'keyboard');
  const pad = make('div',root,'pad');
  let magnify=false, feedback=true, separate=false, hiddenTools=[], custom=[], favorites=[];
  const defaults=['Ctrl+C','Ctrl+V','Ctrl+X','Ctrl+A','Ctrl+Z','Ctrl+S','Alt+F4','Ctrl+W','Win+D',
    'Win+Tab','Win+P','Alt+Shift','Alt+Tab','Ctrl+Alt+Del','Ctrl+F','Ctrl+Shift+Esc','Win+R','Win+E'];
  let phrases=[],shelfOrder=[];
  function shortcuts(){
    const all=[...custom,...phrases.map(p=>p.name),...defaults];
    return [...new Set([...favorites,...shelfOrder,...all])].filter(k=>all.includes(k));
  }
  function star(k){
    favorites=favorites.includes(k)?favorites.filter(x=>x!==k):[k,...favorites];
    saveOptions();
  }
  const glass=native?make('canvas',root,'loupe'):null;
  if(glass){glass.width=glass.height=220;glass.hidden=true;}
  function loupe(){
    if(!glass||!magnify||!surface||!bounds)return;
    if(native.video){native.loupe(x,y);return;}
    const r=surface.getBoundingClientRect(),px=x*innerWidth,py=y*innerHeight;
    const gx=(px-r.x)/r.width*surface.width,gy=(py-r.y)/r.height*surface.height;
    const g=glass.getContext('2d');
    g.clearRect(0,0,220,220);
    g.drawImage(surface,gx-55,gy-55,110,110,0,0,220,220);
    g.fillStyle='#f04444';g.fillRect(109,99,2,22);g.fillRect(99,109,22,2);
    glass.style.left=clamp(px-55,4,innerWidth-114)+'px';
    glass.style.top=(py>150?py-143:py+28)+'px';
    glass.hidden=false;
    clearTimeout(loupe.timer);
    loupe.timer=setTimeout(()=>glass.hidden=true,950);
  }
  const resume = button(root,'返回触控',()=>{raw=false;restartInput();layout();},'mouse');
  resume.className = 'return';
  panel.hidden = pad.hidden = keyboard.hidden = resume.hidden = true;
  const lock = button(topTools,'锁定触控',()=>{
    cancelGesture();
    locked = !locked;
    hidePad();
    changeIcon(lock,locked?'lock':'unlock',locked?'解锁触控':'锁定触控');
    layout();
  },'unlock');
  const mouse = button(topTools,'虚拟鼠标',()=>{
    cancelGesture();
    releasePad();
    panel.hidden = true;
    pad.hidden = false;
    extra.hidden = true;
    changeIcon(fold,'down','展开鼠标');
    layout();
  },'mouse');
  button(bottomTools,'远程键盘',()=>{
    stopExternal();
    panel.hidden=true;
    if(keyboard.hidden) keyboard.hidden=false;
    else closeKeyboard();
    layout();
  },'keyboard');
  button(bottomTools,'连接状态',()=>openPanel('连接状态'),'status');
  if(native)button(bottomTools,'画面与媒体',native.tools,'screen');
  button(bottomTools,'更多操作',()=>openPanel('更多操作'),'more');
  const compact = button(bottomTools,'收起工具栏',()=>{
    const folded = compact.getAttribute('aria-label')==='收起工具栏';
    for(const child of bottomTools.children) if(child !== compact) child.hidden=folded||hiddenTools.includes(tools.indexOf(child));
    changeIcon(compact,folded?'up':'close',folded?'展开工具栏':'收起工具栏');
    layout();
  },'close');
  // Compact rows move as a pair so individual buttons cannot overlap the lower toolbar.
  let dockDrag=null, blockDockClick=false;
  const dockOffset=practice?[.19,.22]:[0,0];
  const tools=Array.from(bottomTools.children).slice(0,-1);
  const moreIndex=tools.length-1;
  let order=tools.map((_,i)=>i);
  const independent=[[0,1],[0,1]];
  function saveOptions(){
    native?.save({left:pad.classList.contains('left-handed'),direct,protect,autoFold,gain,scrollGain,
      alpha:pad.dataset.opacity||.74,feedback,magnify,dockOffset,independent,separate,hiddenTools,order,custom,favorites,phrases,shelfOrder});
  }
  function arrange(){
    for(const i of order) {
      bottomTools.insertBefore(tools[i],compact);
      tools[i].hidden=hiddenTools.includes(i);
    }
    changeIcon(compact,'close','收起工具栏');
    layout();
  }
  if(native)native.apply=o=>{
    if(!o)return;
    pad.classList.toggle('left-handed',!!o.left);
    direct=o.direct!==false;protect=o.protect!==false;autoFold=!!o.autoFold;
    gain=o.gain||1;scrollGain=o.scrollGain||1;
    feedback=o.feedback!==false;magnify=!!o.magnify;separate=!!o.separate;
    if(o.dockOffset)Object.assign(dockOffset,o.dockOffset);
    if(o.independent)Object.assign(independent,o.independent);
    if(o.order?.slice().sort().join()===tools.map((_,i)=>i).join())order=o.order;
    hiddenTools=(o.hiddenTools||[]).filter(i=>i!==moreIndex);custom=o.custom||[];favorites=o.favorites||[];
    phrases=o.phrases||[];shelfOrder=o.shelfOrder||[];
    pad.dataset.opacity=o.alpha||.74;
    pad.style.setProperty('--white','rgba(255,255,255,'+pad.dataset.opacity+')');
    arrange();
  };
  const independentDock=()=>separate&&getComputedStyle(topTools).flexDirection==='column';
  function positionDock() {
    const index=innerWidth>innerHeight?1:0;
    const room=Math.max(0,rail.offsetHeight-bottomTools.offsetHeight-topTools.offsetHeight-8);
    topTools.style.transform='translateY('+Math.round(dockOffset[index]*room)+'px)';
    if(independentDock()){
      topTools.style.transform='none';
      const available=Math.max(0,room+(!mouse.hidden?50:0));
      let [a,b]=independent[index].map(v=>v*available);
      if(!mouse.hidden&&Math.abs(a-b)<50){
        const low=clamp(Math.min(a,b),0,Math.max(0,available-50));
        [a,b]=a<=b?[low,low+50]:[low+50,low];
      }
      lock.style.transform='translateY('+a+'px)';
      mouse.style.transform='translateY('+(b-50)+'px)';
    }else lock.style.transform=mouse.style.transform='';
    // Commit the initial position before enabling transitions. The very first
    // tap must not chase a button sliding into place from the top of the page.
    if(sessionReady && !raw && !topTools.classList.contains('placed')) {
      topTools.getBoundingClientRect();
      topTools.classList.add('placed');
    }
    return room;
  }
  topTools.onpointerdown=e=>{
    if(dockDrag) return;
    blockDockClick=false;
    const button=e.target.closest('button');
    if(!button) return;
    button.setPointerCapture(e.pointerId);
    dockDrag={id:e.pointerId,tool:button===mouse?1:0,x:e.clientX,y:e.clientY,
      start:(independentDock()?button:topTools).getBoundingClientRect().top-rail.getBoundingClientRect().top};
  };
  topTools.onpointermove=e=>{
    if(!dockDrag || dockDrag.id!==e.pointerId) return;
    const delta=e.clientY-dockDrag.y;
    if(!blockDockClick && Math.hypot(e.clientX-dockDrag.x,delta)<7) return;
    blockDockClick=true;
    topTools.classList.add('moving');
    const room=positionDock();
    if(independentDock())independent[innerWidth>innerHeight?1:0][dockDrag.tool]=clamp((dockDrag.start+delta)/Math.max(1,room+(mouse.hidden?0:50)),0,1);
    else if(room>0) dockOffset[innerWidth>innerHeight?1:0]=clamp((dockDrag.start+delta)/room,0,1);
    positionDock();
  };
  topTools.onpointerup=topTools.onpointercancel=topTools.onlostpointercapture=e=>{
    if(dockDrag && dockDrag.id===e.pointerId) {
      dockDrag=null;
      if(blockDockClick)saveOptions();
      topTools.classList.remove('moving');
    }
  };
  topTools.addEventListener('click',e=>{
    if(blockDockClick && e.detail!==0) {e.preventDefault();e.stopImmediatePropagation();}
    blockDockClick=false;
  },true);

  let autoFold=false, foldTimer;
  function scheduleFold() {
    clearTimeout(foldTimer);
    if(!autoFold || compact.getAttribute('aria-label')!=='收起工具栏' || !sessionReady) return;
    foldTimer=setTimeout(()=>{
      if(!panel.hidden || !keyboard.hidden || dockDrag || rail.querySelector(':active')) scheduleFold();
      else compact.click();
    },6000);
  }
  rail.addEventListener('click',scheduleFold);
  function layout() {
    if (!bounds) return;
    native?.position?.();
    touch.hidden = rail.hidden = raw;
    resume.hidden = !raw;
    mouse.hidden = locked || !pad.hidden;
    const sideKeys=!keyboard.hidden && innerHeight<=500 && innerWidth>innerHeight;
    if(!keyboard.hidden && innerHeight-keyboard.offsetHeight<115 && !sideKeys) {
      rail.style.visibility='hidden';
    } else rail.style.visibility='visible';
    const offset = keyboard.hidden || sideKeys ? 0 : keyboard.offsetHeight;
    rail.style.bottom = (12+offset)+'px';
    Object.assign(touch.style,{left:bounds.x*innerWidth+'px',top:bounds.y*innerHeight+'px',
      width:bounds.width*innerWidth+'px',height:bounds.height*innerHeight+'px'});
    arrow.hidden = (direct || locked) && pad.hidden;
    restore.hidden=(zoom===1 && !native?.overflow) || locked || !external.hidden || raw || !panel.hidden;
    arrow.style.left = (x-bounds.x)*innerWidth+'px';
    arrow.style.top = (y-bounds.y)*innerHeight+'px';
    if(!pad.hidden) {
      const leftHanded=pad.classList.contains('left-handed');
      const minX=(sideKeys ? keyboard.offsetWidth : 0)+(leftHanded ? 14 : sideKeys ? 8 : 4);
      const maxX=innerWidth-pad.offsetWidth-(sideKeys?12:56);
      const minY=sideKeys?85:external.hidden?30:76;
      const maxY=innerHeight-pad.offsetHeight-offset-(sideKeys?62:12);
      pad.style.visibility=(maxX<minX || maxY<minY || !panel.hidden) ? 'hidden' : 'visible';
      mouse.hidden=locked || pad.style.visibility==='visible';
      const originX=leftHanded ? x*innerWidth-12-pad.offsetWidth : x*innerWidth+12;
      pad.style.left = clamp(originX,minX,maxX)+'px';
      pad.style.top = clamp(y*innerHeight+17,minY,maxY)+'px';
    }
    positionDock();
  }
  function point(nx,ny) {
    x=clamp(nx,bounds.x,bounds.x+bounds.width);
    y=clamp(ny,bounds.y,bounds.y+bounds.height);
    send('point',{x,y});
    loupe();
    if(!arrow.hidden || !pad.hidden) layout();
  }
  function move(dx,dy) {point(x+dx*gain/innerWidth,y+dy*gain/innerHeight);}
  function click(b) {send('down',{button:b});send('up');}
  function hidePad() {pad.hidden=true;releasePad();layout();}

  const fingers = new Map();
  // Transform only the video, never the console, login page or touch layer.
  // The bridge uses the transformed DOM rect for HID and capture coordinates.
  let surface, reportSurface, zoom=1, tx=0, ty=0, pinch, pan;
  function moveOverlay(nx,ny) {
    x=clamp(nx,bounds.x,bounds.x+bounds.width);
    y=clamp(ny,bounds.y,bounds.y+bounds.height);
    // A local zoom must not move the remote pointer. Rebase the bridge's
    // client coordinates before the next relative click or wheel event.
    pointerDirty=true;
    layout();
  }
  const restore=button(root,'恢复',()=>{
    cancelGesture();
    releasePad();
    fitDesktop();
    if(native?.overflow)native.fit();
  },'retry',true);
  restore.className='restore';
  restore.hidden=true;
  function fitDesktop(notify=true) {
    if(zoom===1 && !tx && !ty) return;
    const r=surface.getBoundingClientRect();
    const fx=(x*innerWidth-r.left)/r.width, fy=(y*innerHeight-r.top)/r.height;
    surface.style.removeProperty('scale');
    surface.style.removeProperty('translate');
    zoom=1;tx=ty=0;
    restore.hidden=true;
    if(!notify || !surface.isConnected) return;
    reportSurface();
    const base=surface.getBoundingClientRect();
    if(Number.isFinite(fx+fy)) {
      moveOverlay((base.left+fx*base.width)/innerWidth,(base.top+fy*base.height)/innerHeight);
    }
  }
  function transformDesktop(scale,ax,ay,dx=0,dy=0) {
    if(!surface?.isConnected || locked || !('scale' in surface.style)) return;
    if(zoom===1 && !tx && !ty) {
      const style=getComputedStyle(surface);
      if(surface.style.scale || surface.style.translate ||
         style.scale!=='none' || style.translate!=='none') return;
    }
    scale=clamp(scale,1,4);
    if(scale<=1.01 && !native?.overflow) {fitDesktop();return;}
    const r=surface.getBoundingClientRect();
    const w=r.width/zoom,h=r.height/zoom;
    const cx=r.left+r.width/2-tx,cy=r.top+r.height/2-ty;
    const ratio=scale/zoom;
    const limit=(size,viewport,delta)=>{
      const reach=Math.max(0,(size*scale-Math.min(size,viewport))/2);
      return clamp(delta,-reach,reach);
    };
    const oldX=tx,oldY=ty;
    tx=limit(w,innerWidth,tx*ratio+(ax-cx)*(1-ratio)+dx);
    ty=limit(h,innerHeight,ty*ratio+(ay-cy)*(1-ratio)+dy);
    zoom=scale;
    surface.style.scale=String(scale);
    surface.style.translate=tx+'px '+ty+'px';
    reportSurface();
    moveOverlay((cx+tx+(x*innerWidth-cx-oldX)*ratio)/innerWidth,
      (cy+ty+(y*innerHeight-cy-oldY)*ratio)/innerHeight);
  }
  if(native)native.resized=()=>{
    fitDesktop(false);
    if(surface?.isConnected){reportSurface();layout();}
  };
  addEventListener('resize',()=>{cancelGesture();fitDesktop();});
  // An external mouse already reports button transitions. Never infer a
  // long-press, drag threshold or tap from its elapsed time or movement.
  let mousePress=null;
  function releaseMouse() {
    if(!mousePress) return;
    mousePress=null;
    send('up');
  }
  function acceptsMouse() {
    return sessionReady && !raw && panel.hidden && !document.hidden &&
      !fingers.size && !padPointer && !dockDrag;
  }
  function mousePoint(e) {
    point(e.clientX/innerWidth,e.clientY/innerHeight);
  }
  let ignored=false, dragging=false, dragButtonDown=false, scrolling=false, scroll=0, scrollGain=1;
  let mouseWheelX=0, mouseWheelY=0, lastWheelTime=0;
  function resetWheel() {
    mouseWheelX=mouseWheelY=lastWheelTime=0;
  }
  function palm(e) {
    if(!protect || e.pointerType!=='touch') return false;
    const edge=e.currentTarget===touch ?
      Math.min(e.clientX-bounds.x*innerWidth,(bounds.x+bounds.width)*innerWidth-e.clientX,
        e.clientY-bounds.y*innerHeight,(bounds.y+bounds.height)*innerHeight-e.clientY) :
      Math.min(e.clientX,innerWidth-e.clientX,e.clientY,innerHeight-e.clientY);
    return Math.max(e.width,e.height)>=(edge<=10?60:88);
  }
  function rejectGesture() {
    // Drain this contact group without suppressing the next independent tap.
    if(dragButtonDown) send('up');
    dragButtonDown=false;
    ignored=true;
  }
  function cancelGesture() {
    releaseMouse();
    rejectGesture();
    dragging=scrolling=ignored=false;
    fingers.clear();
    pinch=pan=null;
    scroll=0;
    resetWheel();
  }
  // Bound a single report to eight notches. Drop excess instead of replaying
  // it after the user stops scrolling.
  const ticks=value=>clamp(Math.trunc(value),-8,8) || 0;
  function wheel(dy) {
    scroll+=dy*scrollGain;
    const steps=ticks(scroll/14);
    if(steps) {
      if(feedback && padPointer) native?.haptic('tick');
      send('wheel',{x:0,y:120*steps});
      scroll%=14;
    }
  }
  touch.onpointerdown = e => {
    e.preventDefault();
    if(!panel.hidden) {panel.hidden=true;layout();return;}
    if(mousePress || padPointer!==null) return;
    if(e.pointerType==='mouse') {
      if(!acceptsMouse() || e.button<0 || e.button>2) return;
      touch.setPointerCapture(e.pointerId);
      mousePoint(e);
      mousePress={id:e.pointerId,mask:[1,4,2][e.button]};
      send('down',{button:e.button});
      return;
    }
    touch.setPointerCapture(e.pointerId);
    if(palm(e) || fingers.size>=3 || dragging || scrolling ||
        (fingers.size===2 && (locked || (zoom===1&&!native?.overflow)))) rejectGesture();
    fingers.set(e.pointerId,{x:e.clientX,y:e.clientY,px:e.clientX,py:e.clientY,t:e.timeStamp,button:e.button,drift:0});
    if(!ignored && fingers.size===3) {
      pinch=null;
      pan=true;
    }
  };
  touch.onpointermove = e => {
    if(e.pointerType==='mouse') {
      // Pointer Events report additional buttons as moves. The bridge can
      // own one button at a time, so release it as soon as its bit clears.
      if(mousePress) {
        if(mousePress.id!==e.pointerId) return;
        if(!(e.buttons & mousePress.mask)) {releaseMouse();return;}
      } else if(e.buttons) return;
      if(acceptsMouse()) mousePoint(e);
      return;
    }
    const f=fingers.get(e.pointerId);
    if(!f || ignored) return;
    if(palm(e)) {rejectGesture();return;}
    const dx=e.clientX-f.px, dy=e.clientY-f.py;
    f.px=e.clientX;f.py=e.clientY;
    const dist=Math.hypot(e.clientX-f.x,e.clientY-f.y);
    f.drift=Math.max(f.drift,dist);
    if(pan) {
      transformDesktop(zoom,0,0,dx/3,dy/3);
    } else if(fingers.size===2) {
      const [a,b]=fingers.values();
      const first=a.py-a.y, second=b.py-b.y;
      const span=Math.hypot(a.px-b.px,a.py-b.py);
      const initial=Math.hypot(a.x-b.x,a.y-b.y);
      if((!locked||native) && !scrolling && initial>=18 && (pinch ||
           (a.drift>2 && b.drift>2 && Math.abs(span-initial)>10 &&
           (a.px-a.x)*(b.px-b.x)+first*second<0))) {
        pinch??={scale:zoom};
        if(locked){
          const steps=ticks((span-(pinch.span??initial))/24);
          if(steps && !heldUsages.has(224)){
            pinch.span=span;
            send('keyDown',{button:224});
            send('wheel',{x:0,y:steps*120});
            send('keyUp',{button:224});
          }
          return;
        }
        transformDesktop(pinch.scale*span/initial,(a.x+b.x)/2,(a.y+b.y)/2);
        return;
      }
      if(!scrolling) {
        // Both fingers must move together. Pinching and staggered contacts
        // must not send wheel ticks or a right click on release.
        const lateral=Math.abs(a.px-a.x)+Math.abs(b.px-b.x);
        if(Math.min(Math.abs(first),Math.abs(second))>3 && first*second<0) rejectGesture();
        else if(first*second>0 && Math.min(Math.abs(first),Math.abs(second))>3 &&
                Math.abs(first+second)>Math.max(14,lateral)) {
          scrolling=true;
          wheel(-(first+second)/2);
        }
      } else wheel(-dy/2);
    } else if(!scrolling && (dragging || dist>(protect?9:5))) {
      const absolute=(direct || locked) && pad.hidden;
      if(!dragging) {
        if(absolute) {
          point(f.x/innerWidth,f.y/innerHeight);
          send('down',{button:0});
          dragButtonDown=true;
        } else move(f.px-f.x,f.py-f.y);
        dragging=true;
      } else if(!absolute) move(dx,dy);
      if(absolute) point(f.px/innerWidth,f.py/innerHeight);
    }
  };
  touch.onpointerup = e => {
    if(e.pointerType==='mouse') {
      if(mousePress?.id===e.pointerId) releaseMouse();
      return;
    }
    const f=fingers.get(e.pointerId);
    if(!f) return;
    if(palm(e)) rejectGesture();
    if(pan || pinch) ignored=true;
    if(!ignored && !scrolling && !dragging) {
      const second=fingers.size===2;
      const limit=second?7:9;
      const contacts=[...fingers.values()];
      const stable=contacts.every(p=>p.drift<=limit && (!second || e.timeStamp-p.t<=400)) &&
        Math.hypot(e.clientX-f.x,e.clientY-f.y)<=limit;
      if(stable) {
        const long=e.timeStamp-f.t>550;
        if(direct || locked || !pad.hidden) {
          const [a,b=a]=contacts;
          point((a.x+b.x)/(2*innerWidth),(a.y+b.y)/(2*innerHeight));
        }
        click(second || long || f.button===2 ? 2 : 0);
      }
      ignored=true;
    }
    fingers.delete(e.pointerId);
    if(!fingers.size) cancelGesture();
  };
  touch.onpointercancel=touch.onlostpointercapture=e=>{
    if(mousePress?.id===e.pointerId) releaseMouse();
    else if(fingers.has(e.pointerId)) cancelGesture();
  };
  touch.oncontextmenu=e=>e.preventDefault();
  // Precision trackpads arrive as small pixel deltas. Preserve a normal
  // mouse notch (48–120 px), coalesced notches and independent X/Y motion.
  function wheelUnits(delta,mode) {
    if(mode===2) return delta*8;
    if(mode===1) return delta/3;
    const size=Math.abs(delta);
    return Math.sign(delta)*(size<48 ? size/48 : Math.max(1,size/120));
  }
  touch.onwheel=e=>{
    e.preventDefault();
    if(!acceptsMouse() || (!e.deltaX && !e.deltaY)) return;
    const mode=e.deltaMode;
    if(!Number.isFinite(e.deltaX) || !Number.isFinite(e.deltaY)) return;
    if(e.timeStamp-lastWheelTime>350) resetWheel();
    lastWheelTime=e.timeStamp;
    if(mouseWheelX*e.deltaX<0) mouseWheelX=0;
    if(mouseWheelY*e.deltaY<0) mouseWheelY=0;
    mouseWheelX+=wheelUnits(e.deltaX,mode)*scrollGain;
    mouseWheelY+=wheelUnits(e.deltaY,mode)*scrollGain;
    const dx=ticks(mouseWheelX), dy=ticks(mouseWheelY);
    if(!dx && !dy) return;
    mouseWheelX%=1;
    mouseWheelY%=1;
    mousePoint(e);
    send('wheel',{x:dx*120,y:dy*120});
  };
  const head=make('div',pad);
  const grip=button(head,'移动指针',null);
  grip.className='grip';grip.textContent='';
  const fold=button(head,'展开鼠标',()=>{
    releasePad();
    extra.hidden=!extra.hidden;
    changeIcon(fold,extra.hidden?'down':'up',extra.hidden?'展开鼠标':'收起鼠标');
    layout();
  },'down');
  const extra=make('div',pad,'buttons');
  // Exactly one owner across the grip, wheel and mouse buttons. A cancelled
  // pointer must not resume a drag if the WebView regains focus mid-contact.
  let padPointer=null;
  function releasePad() {
    if(!padPointer) return;
    const {end}=padPointer;
    padPointer=null;
    end();
  }
  function capture(b, begin, delta, end, tap) {
    let ox,oy,initialX,initialY,moved;
    b.onpointerdown=e=>{
      if(mousePress || padPointer || fingers.size || palm(e)) return;
      b.setPointerCapture(e.pointerId);
      padPointer={id:e.pointerId,end,competing:false};
      initialX=ox=e.clientX;initialY=oy=e.clientY;moved=false;
      begin();
    };
    b.onpointermove=e=>{
      if(e.pointerId!==padPointer?.id) return;
      if(palm(e)) {releasePad();return;}
      if(tap && !moved && Math.hypot(e.clientX-initialX,e.clientY-initialY)<5) return;
      moved=true;
      delta(e.clientX-ox,e.clientY-oy);ox=e.clientX;oy=e.clientY;
    };
    b.onlostpointercapture=b.onpointerup=b.onpointercancel=e=>{
      if(padPointer?.id!==e.pointerId) return;
      const single=!padPointer.competing;
      releasePad();
      if(tap && e.type==='pointerup' && single && !moved && !palm(e) &&
          Math.hypot(e.clientX-initialX,e.clientY-initialY)<5) tap();
    };
  }
  addEventListener('pointerdown',()=>{if(padPointer) padPointer.competing=true;},true);
  capture(grip,()=>{},move,()=>{},()=>{point(x,y);click(0);});
  for(const [label,b] of [['L',0],['R',2]]) {
    capture(button(extra,label,null),()=>{
      if(feedback)native?.haptic('button');
      send('down',{button:b});
    },move,()=>send('up'));
  }
  capture(button(extra,'滚轮',null,'wheel'),()=>{scroll=0;},(_,dy)=>wheel(dy),()=>{scroll=0;});
  extra.lastChild.className='wheel';
  button(pad,'关闭鼠标',hidePad,'close').className='dismiss';

  // US physical key positions, shared by the keycaps, HID chords and DOM fallback.
  const digits=[...'1234567890'].map((n,i)=>[n,'!@#$%^&*()'[i],'Digit'+n]);
  const punctuation=[
    ['\x60','~','Backquote'],['-','_','Minus'],['=','+','Equal'],['\\','|','Backslash'],
    ['[','{','BracketLeft'],[']','}','BracketRight'],[';',':','Semicolon'],["'",'"','Quote'],
    [',','<','Comma'],['.','>','Period'],['/','?','Slash']
  ];
  const printable=new Map([...digits,...punctuation].map(pair=>[pair[2],pair]));
  const mods={Ctrl:'ControlLeft',Alt:'AltLeft',Shift:'ShiftLeft',Win:'MetaLeft'};
  const special={Tab:'Tab',Esc:'Escape','空格':'Space','退格':'Backspace','回车':'Enter',Ins:'Insert',Del:'Delete',
    Home:'Home',End:'End',PgUp:'PageUp',PgDn:'PageDown','←':'ArrowLeft','↑':'ArrowUp','↓':'ArrowDown','→':'ArrowRight',
    Prt:'PrintScreen',Pau:'Pause',Scr:'ScrollLock','菜单':'ContextMenu',Caps:'CapsLock'};
  const physical=new Map([...Object.entries(special),...Array.from({length:12},(_,i)=>['F'+(i+1),'F'+(i+1)]),
    ...[...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'].map(c=>[c,'Key'+c]),...[...printable].map(([code,[c]])=>[c,code])]);
  function runShortcut(chord){
    const phrase=phrases.find(p=>p.name===chord);
    if(!phrase){
      send('keys',{codes:chord.split('+').map(c=>mods[c]||physical.get(c))});
      return;
    }
    openPanel('键入「'+phrase.name+'」？');
    const preview=make('p',panel,null,phrase.text);
    preview.style.cssText='white-space:pre-wrap;overflow-wrap:anywhere;user-select:text';
    make('p',panel,null,'请先选中电脑输入框，切换到美式英文键盘并关闭大写锁定。不会自动按回车。');
    const back=()=>{panel.hidden=true;drawKeys(1);keyboard.hidden=false;layout();};
    button(panel,'取消',back);
    button(panel,'键入',()=>{
      if(!sessionReady||document.hidden||panel.hidden||!phrases.includes(phrase))return;
      back();typePhrase(phrase.text);
    });
  }
  function typePhrase(text){
    for(const c of text){
      const shifted=[...printable].find(([,pair])=>pair[1]===c);
      const code=c===' '?'Space':shifted?.[0]||physical.get(c.toUpperCase());
      if(!code)return;
      send('keys',{codes:shifted||/[A-Z]/.test(c)?['ShiftLeft',code]:[code]});
    }
  }
  // The bridge receives this constructor locally. Leave the site's keyboard
  // events alone and keep event.code unchanged for physical-key listeners.
  function InputKeyEvent(type,init) {
    const pair=printable.get(init.code);
    return new window.KeyboardEvent(type,pair ? {...init,key:pair[init.shiftKey?1:0]} : init);
  }
  // Inverse of the bridge's hidCode table. Forward physical positions only,
  // never the composed characters or text of the page's focused inputs.
  const usages=new Map();
  function usageRange(first,codes) {codes.forEach((code,i)=>usages.set(code,first+i));}
  usageRange(4,[...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'].map(c=>'Key'+c));
  usageRange(30,digits.map(pair=>pair[2]));
  usageRange(40,['Enter','Escape','Backspace','Tab','Space','Minus','Equal','BracketLeft','BracketRight',
    'Backslash','IntlHash','Semicolon','Quote','Backquote','Comma','Period','Slash','CapsLock']);
  usageRange(58,Array.from({length:12},(_,i)=>'F'+(i+1)));
  usageRange(70,['PrintScreen','ScrollLock','Pause','Insert','Home','PageUp','Delete','End','PageDown',
    'ArrowRight','ArrowLeft','ArrowDown','ArrowUp','NumLock','NumpadDivide','NumpadMultiply',
    'NumpadSubtract','NumpadAdd','NumpadEnter']);
  usageRange(89,[...'1234567890'].map(n=>'Numpad'+n));
  usageRange(99,['NumpadDecimal','IntlBackslash','ContextMenu']);
  usageRange(224,['ControlLeft','ShiftLeft','AltLeft','MetaLeft','ControlRight','ShiftRight','AltRight','MetaRight']);
  const heldUsages=new Set();
  const external=button(root,'外接键盘',stopExternal,'close',true);
  external.className='external';
  external.setAttribute('aria-label','停止外接键盘');
  external.hidden=true;
  function releaseExternal() {
    const held=[...heldUsages].reverse();
    heldUsages.clear();
    for(const button of held) send('keyUp',{button});
  }
  function stopExternal() {
    if(external.hidden) return;
    external.hidden=true;
    releaseExternal();
    touch.removeAttribute('tabindex');
    layout();
  }
  function startExternal(event) {
    if(!event.isTrusted || !sessionReady || raw || document.hidden) return;
    panel.hidden=true;
    touch.tabIndex=-1;
    touch.focus({preventScroll:true});
    external.hidden=root.activeElement!==touch;
    if(external.hidden) touch.removeAttribute('tabindex');
    layout();
  }
  function externalKey(e) {
    if(!e.isTrusted || external.hidden || root.activeElement!==touch || !sessionReady ||
       raw || !panel.hidden || !keyboard.hidden || document.hidden) return;
    const button=usages.get(e.code);
    if(button===undefined) return;
    e.preventDefault();
    e.stopPropagation();
    if(e.type==='keydown') {
      if(e.repeat || e.isComposing || e.keyCode===229 || heldUsages.has(button)) return;
      heldUsages.add(button);
      send('keyDown',{button});
    } else if(heldUsages.delete(button)) send('keyUp',{button});
  }
  // Only this non-editable, explicitly focused desktop receives key events.
  touch.addEventListener('keydown',externalKey);
  touch.addEventListener('keyup',externalKey);
  touch.addEventListener('blur',stopExternal);

  const modifiers=new Set();
  let cancelHold=()=>{};
  // A second contact could move focus to a different field while a key repeats.
  addEventListener('pointerdown',()=>{cancelHold();resetWheel();},true);
  addEventListener('resize',()=>cancelHold());
  function closeKeyboard() {
    keyboard.hidden=true;
    drawKeys();
  }
  function key(code, shifted=false) {
    const codes=new Set(modifiers);
    if(shifted) codes.add('ShiftLeft');
    codes.add(code);
    send('keys',{codes:[...codes]});
    modifiers.clear();
    keyboard.querySelectorAll('.row button.active').forEach(el=>el.classList.remove('active'));
  }
  // Symbols preview on hold. Only unmodified Backspace and arrow keys repeat.
  function holdKey(parent,label,code,symbol) {
    const b=button(parent,label,e=>{
      // TalkBack and keyboard activation may arrive without a pointer sequence.
      if(!e.detail && !e.pointerType && b.isConnected && !keyboard.hidden) key(code);
    });
    const hint=symbol && make('small',b,null,symbol);
    b.setAttribute('aria-description',symbol?'长按输入 '+symbol:'长按连续输入，滑出停止');
    let owner=null, held=false, count=0;
    function inside(e) {
      const r=b.getBoundingClientRect();
      return e.clientX>=r.left && e.clientX<r.right && e.clientY>=r.top && e.clientY<r.bottom;
    }
    b.onpointerdown=e=>{
      if(!e.isPrimary || e.button!==0) return;
      if(palm(e)) return;
      owner=e.pointerId;
      b.setPointerCapture(owner);
      let timer;
      const repeat=()=>{
        if(!sessionReady || document.hidden || !b.isConnected || keyboard.hidden ||
           !b.hasPointerCapture(owner) || modifiers.size) {
          cancelHold();
          return;
        }
        // Send complete strokes. Never leave a remote key down or replay missed ticks.
        b.classList.add('preview');
        count++;
        key(code);
        if(count<50 && owner!==null) timer=setTimeout(repeat,90);
      };
      if(symbol) timer=setTimeout(()=>{
        held=true;
        b.classList.add('preview');
        b.firstChild.nodeValue=symbol;
        hint.textContent=label;
      },430);
      else if(!modifiers.size) timer=setTimeout(repeat,480);
      cancelHold=()=>{
        clearTimeout(timer);
        owner=null;
        held=false;
        count=0;
        b.classList.remove('preview');
        if(symbol) {
          b.firstChild.nodeValue=label;
          hint.textContent=symbol;
        }
        cancelHold=()=>{};
      };
    };
    b.onpointermove=e=>{if(owner===e.pointerId && (!inside(e) || palm(e))) cancelHold();};
    b.onpointercancel=b.onlostpointercapture=e=>{if(owner===e.pointerId) cancelHold();};
    b.onpointerup=e=>{
      if(owner!==e.pointerId) return;
      const shifted=held, tapped=count===0 && inside(e) && !palm(e);
      cancelHold();
      if(tapped && b.isConnected && !keyboard.hidden) key(code,shifted);
    };
    b.oncontextmenu=e=>e.preventDefault();
  }
  function drawKeys(tab=0) {
    cancelHold();
    keyboard.dataset.tab=String(tab);
    keyboard.scrollTop=0;
    keyboard.dataset.rows=tab===0 || tab===1 || tab===3 ? '6':'5';
    keyboard.replaceChildren();
    modifiers.clear();
    const tabs=make('div',keyboard,'tabs');
    ['PC','快捷键','数字','功能键','符号'].forEach((title,i)=>{
      button(tabs,title,()=>{drawKeys(i);layout();}).classList.toggle('active',i===tab);
    });
    if(native)button(tabs,'系统',()=>{closeKeyboard();layout();native.type();});
    button(tabs,'收起键盘',()=>{closeKeyboard();layout();},'close');
    const row=()=>make('div',keyboard,'row');
    const fixed=(entries)=>{
      const r=row();
      for(const [label,code] of entries) {
        if(code==='Backspace' || code.startsWith('Arrow')) {
          holdKey(r,label,code);
          continue;
        }
        const b=button(r,label,()=>{
          if(code.endsWith('Left') && !code.startsWith('Arrow')) {
            if(modifiers.has(code)) modifiers.delete(code);else modifiers.add(code);
            b.classList.toggle('active',modifiers.has(code));
          } else key(code);
        });
        if(label==='空格') b.className='space';
      }
    };
    if(tab===0 || tab===4) {
      fixed([['Esc','Escape'],['Ctrl','ControlLeft'],['Shift','ShiftLeft'],['Alt','AltLeft'],['Win','MetaLeft'],['⌫','Backspace']]);
      const numbers=row();
      digits.forEach(([label,symbol,code])=>holdKey(numbers,label,code,symbol));
      if(tab===4) {
        for(const group of [punctuation.slice(0,6),punctuation.slice(6)]) {
          const r=row();
          r.classList.add('symbols');
          group.forEach(([label,symbol,code])=>holdKey(r,label,code,symbol));
        }
        fixed([['Tab','Tab'],['←','ArrowLeft'],['空格','Space'],['→','ArrowRight'],['回车','Enter']]);
        return;
      }
      for(const letters of ['qwertyuiop','asdfghjkl','zxcvbnm']) {
        const r=row();
        r.classList.add('letters');
        for(const ch of letters) button(r,ch,()=>key('Key'+ch.toUpperCase()));
      }
      fixed([['Tab','Tab'],['Caps','CapsLock'],['空格','Space'],['菜单','ContextMenu'],['回车','Enter']]);
    } else if(tab===1) {
      const chords=shortcuts();
      let r;
      chords.forEach((chord,i)=>{
        if(i%3===0) r=row();
        const key=button(r,chord,()=>runShortcut(chord));
        if(native)key.oncontextmenu=e=>{
          e.preventDefault();
          star(chord);drawKeys(1);
        };
        key.classList.toggle('active',favorites.includes(chord));
      });
      if(native)button(row(),'编辑组合键 · 长按收藏',()=>openPanel('组合键'));
    } else if(tab===2) {
      if(native){
        fixed([['Num','NumLock'],['÷','NumpadDivide'],['*','NumpadMultiply'],['−','NumpadSubtract']]);
        for(const [group,last] of [['789',['+','NumpadAdd']],['456',['⌫','Backspace']],['123',['Tab','Tab']]])
          fixed([...[...group].map(n=>[n,'Numpad'+n]),last]);
        fixed([['0','Numpad0'],['.','NumpadDecimal'],['确认','NumpadEnter']]);
        return;
      }
      for(const group of ['789','456','123']) fixed([...group].map(n=>[n,'Digit'+n]));
      fixed([['.','Period'],['0','Digit0'],['⌫','Backspace']]);
      fixed([['-','Minus'],['空格','Space'],['回车','Enter']]);
    } else {
      for(let i=1;i<=12;i+=4) fixed([i,i+1,i+2,i+3].map(n=>['F'+n,'F'+n]));
      fixed([['Home','Home'],['End','End'],['PgUp','PageUp'],['PgDn','PageDown']]);
      fixed([['Ins','Insert'],['Del','Delete'],['↑','ArrowUp'],['Enter','Enter']]);
      fixed([['Esc','Escape'],['←','ArrowLeft'],['↓','ArrowDown'],['→','ArrowRight']]);
    }
  }
  if(native){
    let swipe;
    keyboard.addEventListener('pointerdown',e=>{
      swipe=e.isPrimary&&e.pointerType==='touch'&&!palm(e)?{id:e.pointerId,x:e.clientX,y:e.clientY}:null;
    },true);
    keyboard.addEventListener('pointercancel',()=>swipe=null,true);
    keyboard.addEventListener('pointerup',e=>{
      const start=swipe;swipe=null;
      if(!start||e.pointerId!==start.id||palm(e))return;
      const dx=e.clientX-start.x,dy=e.clientY-start.y;
      if(Math.abs(dx)<Math.max(50,keyboard.offsetWidth*.15)||Math.abs(dx)<2*Math.abs(dy))return;
      const tab=keyboard.dataset.tab;
      if(tab==='0'&&dx<0||tab==='3'&&dx>0){
        cancelHold();drawKeys(tab==='0'?3:0);
      }
    },true);
  }
  drawKeys();
  // Scoped to the injected HID bridge. The device's own video, login and
  // signalling sockets always use the original window.WebSocket.
  let activeSocket=null, rtt=null, pageActive=true, refreshStatus=null;
  const InputSocket = typeof window.WebSocket !== 'function' ? undefined : class extends window.WebSocket {
    constructor(url) {
      if(raw || !pageActive || practice || loginBlocked || !sessionReady) throw new Error('Input inactive');
      super(url);
      activeSocket=this;
      // The shared bridge has a pong deadline once open. Also bound the
      // transport handshake so a stalled upgrade cannot block all retries.
      const deadline=setTimeout(()=>{
        if(this.readyState===InputSocket.CONNECTING) this.close();
      },8000);
      this.addEventListener('open',()=>clearTimeout(deadline),{once:true});
      this.addEventListener('close',()=>{
        clearTimeout(deadline);
        if(activeSocket===this) activeSocket=null;
      },{once:true});
      this.addEventListener('message',event=>{
        if(this!==activeSocket || this.pingAt==null || typeof event.data!=='string') return;
        let packet;
        try { packet=JSON.parse(event.data); } catch { return; }
        // A "loop" event can signal a ready channel but isn't an echoed ping.
        if(packet?.event_type!=='pong') return;
        rtt=Math.round(performance.now()-this.pingAt);
        this.pingAt=null;
        refreshStatus?.();
      });
    }
    send(data) {
      if(data==='{"event_type":"ping","event":{}}') {
        // A loop-only heartbeat must not leave an old latency on screen.
        if(this===activeSocket && this.pingAt!=null) {
          rtt=null;
          refreshStatus?.();
        }
        this.pingAt=performance.now();
      }
      super.send(data);
    }
  };
  function restartInput() {
    if(!sessionReady || raw || !pageActive || document.hidden || practice) return;
    stopExternal();
    cancelGesture();
    releasePad();
    closeKeyboard();
    send('hide');
    send('show');
    layout();
  }
  function showStatus() {
    const row=label=>make('span',make('div',panel,'info',label));
    if(native){
      native.status();
      const fields=['HDMI','鼠标','键盘','音频','视频格式','EDID','码率','帧率','丢包率','网络延迟','传输方式'];
      const values=fields.map(row);
      const input=row('输入通道');
      const retry=button(panel,'重新连接输入',restartInput,'retry',true);
      button(panel,'趋势与诊断',()=>{panel.hidden=true;layout();native.trends();},'status',true);
      const display=(n,unit)=>Number.isFinite(n)?n+' '+unit:'—';
      native.refresh=refreshStatus=()=>{
        if(panel.hidden||!input.isConnected)return;
        const s=native.stats||{},d=native.device||{};
        const data=[d.hdmi,d.mouse,d.keyboard,s.sound?'已启用':'未启用',
          s.metrics==='Direct H.264'?s.metrics:s.codec,d.edid,display(s.kbps,'kbps'),display(s.fps,'fps'),
          s.loss,display(s.rtt,'ms'),s.metrics==='Direct H.264'?'WebSocket':s.metrics];
        data.forEach((text,i)=>values[i].textContent=text||'—');
        input.textContent=channel==='connected'?'在线':channel==='connecting'?'连接中':'离线';
        retry.hidden=channel==='connected';
      };
      refreshStatus();
      return;
    }
    const pixels=row('画面分辨率');
    const route=row('输入通道');
    const latency=practice?null:row('输入往返');
    row('会话').textContent=practice?'练习模式':location.host;
    const hint=make('p',panel);
    const retry=button(panel,'重新连接输入',restartInput,'retry',true);
    retry.className='retry';
    refreshStatus=()=>{
      if(panel.hidden || !pixels.isConnected) return;
      pixels.textContent=resolution?.width && resolution.height ? resolution.width+' × '+resolution.height:'—';
      const live=channel==='connected', pending=channel==='connecting';
      route.textContent=practice?'本地练习':live?'WebSocket':pending?'正在连接':'网页事件';
      route.dataset.state=practice?'practice':live?'connected':pending?'pending':'fallback';
      if(latency) latency.textContent=live && rtt!=null ? rtt+' ms':'—';
      hint.hidden=practice;
      hint.textContent=live?'往返时间仅反映键鼠通道，不含视频延迟。':
        pending?'正在连接键鼠通道，期间仍可尝试网页输入。':
        '键鼠通道未连接，已切换到网页事件。重连不会刷新画面。';
      retry.hidden=practice || live;
      retry.disabled=pending;
    };
    refreshStatus();
  }
  function slider(label,min,max,step,value,format,change) {
    const row=make('label',panel,'setting',label);
    const input=make('input',row);
    const output=make('span',row);
    input.type='range';
    input.min=min;
    input.max=max;
    input.step=step;
    input.value=value;
    input.setAttribute('aria-label',label);
    const display=()=>{
      output.textContent=format(input.valueAsNumber);
      input.setAttribute('aria-valuetext',output.textContent);
    };
    display();
    input.oninput=()=>{display();change(input.valueAsNumber);};
    input.onchange=saveOptions;
  }
  function openPanel(title,edit=null) {
    stopExternal();
    cancelGesture();
    releasePad();
    refreshStatus=null;
    closeKeyboard();
    layout();
    panel.replaceChildren();
    panel.dataset.title=title;
    panel.hidden=false;
    const heading=make('header',panel,null,title);
    layout();
    button(heading,'关闭',()=>{panel.hidden=true;layout();},'close');
    const item=(name,label,fn)=>button(panel,label,fn,name,true);
    const toggle=(name,label,on,fn)=>item(name,label+' · '+(on?'已开启':'已关闭'),()=>{fn();saveOptions();openPanel(title);});
    if(title==='更多操作') {
      item('settings','触控设置',()=>openPanel('触控设置'));
      if(!locked)item('center','框选画面范围',beginTrim);
      item('keyboard','外接键盘',startExternal);
      item('help','手势帮助',()=>openPanel('手势帮助'));
      item('center',(zoom>1||native?.overflow) && !locked?'指针和缩放复位':'指针复位',()=>{
        panel.hidden=true;
        if(!locked) fitDesktop();
        if(!locked&&native?.overflow)native.fit();
        point(bounds.x+bounds.width/2,bounds.y+bounds.height/2);
        layout();
      });
      if(native)item('keyboard','组合键与收藏',()=>openPanel('组合键'));
      if(!practice&&!native) item('page','显示完整网页',()=>{
        panel.hidden=pad.hidden=true;
        fitDesktop();
        cancelGesture();releasePad();
        raw=true;
        send('hide');
        layout();
      });
    } else if(title==='组合键'){
      const phrase=phrases.find(p=>p.name===edit);
      const input=make('input',panel);input.type='text';input.maxLength=32;input.placeholder='例如 Ctrl+Shift+T';
      const isText=phrase||edit==='';
      if(isText){input.placeholder='名称，最多 10 字';input.maxLength=10;}
      input.value=edit||'';
      const content=isText?make('input',panel):null;
      if(content){content.type='text';content.maxLength=64;content.placeholder='常用文本，最多 64 个英文键盘字符';content.value=phrase?.text||'';}
      const tip=make('p',panel,null,isText?'发送前可预览，请勿保存密码。':'支持 Ctrl、Alt、Shift、Win 与字母、数字、F1–F12、导航键和标点。');
      const valid=name=>{
        if(!name||name!==edit&&shortcuts().includes(name)){tip.textContent='名称或组合键重复，请修改。';return false;}
        if(!edit&&custom.length+phrases.length>=32){tip.textContent='最多保存 32 项自定义内容。';return false;}
        return true;
      };
      const changed=(name)=>{
        const replace=list=>list.map(k=>k===edit?name:k);
        shelfOrder=edit?replace(shelfOrder):[name,...shelfOrder];
        favorites=replace(favorites);
        saveOptions();openPanel(title);
      };
      if(isText)item('keyboard','保存常用文本',()=>{
        const name=input.value.trim();
        if(!/^[ -~]{1,64}$/.test(content.value)){tip.textContent='仅支持 1–64 个可打印的英文键盘字符。';return;}
        if(!valid(name))return;
        phrases=[{name,text:content.value},...phrases.filter(p=>p.name!==edit)];
        changed(name);
      });
      else item('keyboard','保存组合键',()=>{
        const parts=input.value.split('+').map(s=>s.trim().toUpperCase());
        const last=[...physical.keys()].find(k=>k.toUpperCase()===parts.at(-1));
        if(last)parts.pop();
        const selected=Object.keys(mods).filter(m=>parts.includes(m.toUpperCase()));
        if(selected.length!==parts.length||!selected.length||(!last&&selected.length<2)){
          tip.textContent='请至少选择两个不同的键，例如 Ctrl+Alt+Del。';return;
        }
        const name=[...selected,...(last?[last]:[])].join('+');
        if(!valid(name))return;
        custom=[name,...custom.filter(k=>k!==edit)];
        changed(name);
      });
      if(edit!==null){
        if(edit)item('close','移除 '+edit,()=>{
          custom=custom.filter(k=>k!==edit);phrases=phrases.filter(p=>p.name!==edit);
          favorites=favorites.filter(k=>k!==edit);shelfOrder=shelfOrder.filter(k=>k!==edit);
          saveOptions();openPanel(title);
        });
        item('more','取消编辑',()=>openPanel(title));
        return;
      }
      item('keyboard','添加常用文本',()=>openPanel(title,''));
      item('keyboard','打开快捷键',()=>{panel.hidden=true;drawKeys(1);keyboard.hidden=false;layout();});
      make('p',panel,null,'点星标置顶，点自定义项修改或移除。');
      const refresh=()=>{const top=panel.scrollTop;openPanel(title);panel.scrollTop=top;};
      const list=shortcuts();
      list.forEach((name,i)=>{
        const row=make('div',panel,'order-row'),fav=favorites.includes(name);
        const entry=button(row,name,defaults.includes(name)?null:()=>openPanel(title,name));
        if(defaults.includes(name))entry.style.background='transparent';
        button(row,fav?'★':'☆',()=>{star(name);refresh();}).setAttribute('aria-label',(fav?'取消收藏 ':'收藏 ')+name);
        for(const d of [-1,1]){
          const j=i+d;
          const b=button(row,d<0?'↑':'↓',()=>{
            [list[i],list[j]]=[list[j],list[i]];
            favorites=list.filter(k=>favorites.includes(k));shelfOrder=list;
            saveOptions();refresh();
          });
          b.setAttribute('aria-label',(d<0?'上移 ':'下移 ')+name);
          b.disabled=j<0||j>=list.length||favorites.includes(list[j])!==fav;
        }
      });
      for(const all of [false,true])item('retry',all?'恢复默认快捷键':'清空快捷键中的常用文本',()=>{
        panel.replaceChildren();
        make('p',panel,null,all?'移除自定义组合键、常用文本和收藏，恢复 18 组默认快捷键？':'移除快捷键中的所有常用文本？');
        item('close','取消',()=>openPanel(title));
        item('retry','确认移除',()=>{
          if(all){custom=[];favorites=[];shelfOrder=[];}
          else{
            const keep=k=>!phrases.some(p=>p.name===k);
            favorites=favorites.filter(keep);shelfOrder=shelfOrder.filter(keep);
          }
          phrases=[];saveOptions();openPanel(title);
        });
      });
    } else if(title==='工具栏'){
      toggle('mouse','独立拖动锁与鼠标',separate,()=>{separate=!separate;layout();});
      for(const [index,i] of order.entries()){
        const row=make('div',panel,'choices');
        button(row,tools[i].getAttribute('aria-label')+(hiddenTools.includes(i)?' · 隐藏':' · 可见'),()=>{
          if(i===moreIndex)return; // More is the way back to the editor.
          hiddenTools=hiddenTools.includes(i)?hiddenTools.filter(x=>x!==i):[...hiddenTools,i];
          arrange();saveOptions();openPanel(title);
        }).disabled=i===moreIndex;
        for(const d of [-1,1])button(row,d<0?'↑':'↓',()=>{
          const j=index+d;
          if(j>=0&&j<order.length){[order[index],order[j]]=[order[j],i];arrange();saveOptions();openPanel(title);}
        });
      }
      item('more','返回触控设置',()=>openPanel('触控设置'));
    } else if(title==='连接状态') {
      showStatus();
    } else if(title.startsWith('键入「')) {
      // The phrase confirmation adds its own preview and actions.
      return;
    } else {
      if(title==='触控设置') {
        if(!locked && pad.hidden) item('mouse',direct?'直接触摸 · 切换为触控板':'触控板 · 切换为直接触摸',()=>{
          direct=!direct;saveOptions();layout();openPanel(title);
        });
        else make('p',panel,null,'请先解锁并关闭虚拟鼠标，再切换触控方式。');
        toggle('settings','防误触',protect,()=>{protect=!protect;});
        if(native){
          toggle('mouse','指针放大镜',magnify,()=>magnify=!magnify);
          toggle('mouse','按键与滚轮轻震',feedback,()=>feedback=!feedback);
          item('settings','工具栏布局',()=>openPanel('工具栏'));
        }
        toggle('mouse','左手模式',pad.classList.contains('left-handed'),()=>pad.classList.toggle('left-handed'));
        toggle('down','工具栏 6 秒后收起',autoFold,()=>{autoFold=!autoFold;scheduleFold();});
        slider('鼠标不透明度',.3,1,.01,pad.dataset.opacity || .74,n=>Math.round(n*100)+'%',n=>{
          pad.dataset.opacity=n;
          pad.style.setProperty('--white','rgba(255,255,255,'+n+')');
        });
        const factor=n=>n.toFixed(2)+'×';
        slider('指针速度',.35,2.2,.05,gain,factor,n=>{gain=n;});
        slider('滚动速度',.5,2,.25,scrollGain,factor,n=>{scrollGain=n;});
      } else {
        make('p',panel,null,'轻点桌面直接点击，长按或双指轻点右击。双指上下滑动滚屏。');
        make('p',panel,null,'双指捏合缩放，放大后三指平移。点「恢复」回到整屏，锁定后保持当前视图。');
        make('p',panel,null,'触控板模式下滑动控制指针，轻点在指针处点击。虚拟鼠标的九点区可滑动定位、轻点左击，展开后按住 L 拖动。');
        make('p',panel,null,'外接鼠标可直接移动指针、按住拖动或用滚轮滚动。松开鼠标后可继续触摸操作。');
        make('p',panel,null,'在「更多操作」点「外接键盘」后，可向电脑发送实体按键，也可继续触摸。点左上角「外接键盘 ×」结束。切到后台或打开菜单时会自动停止。');
        make('p',panel,null,'「符号」页提供美式键盘标点。长按数字或标点预览右上角符号，松开输入，滑出取消。先点 Ctrl、Alt、Shift 或 Win，再点目标键组合输入。');
        make('p',panel,null,'长按退格或方向键可连续输入，滑出键帽即停。组合键只发送一次。');
      }
      item('more','返回更多操作',()=>openPanel('更多操作'));
    }
  }
  // A login page can have a full-size background video, and the device may
  // display a re-authentication form over a running desktop. Inspect only
  // input metadata and visibility, never the contents of the fields.
  const loginSelector=['input[type="password" i]','input[autocomplete~="current-password" i]',
    'input[autocomplete~="new-password" i]','input[autocomplete~="one-time-code" i]',
    'input[autocomplete~="username" i]'].join(',');
  const inputs=document.getElementsByTagName('input');
  const passwordFields=new WeakSet();
  let loginBlocked=false, resumeTimer, latestGeometry=null;
  // The native toolbar requests a clean frame. Block touches while the overlay
  // is invisible and always restore it, even if capture is interrupted.
  let frameTimer;
  const shield=make('div',root);
  shield.style.cssText='position:absolute;inset:0;z-index:10;pointer-events:auto;touch-action:none';
  shield.hidden=true;
  function restoreFrame() {
    if(shield.hidden) return;
    clearTimeout(frameTimer);
    shield.hidden=true;
    host.style.removeProperty('opacity');
  }
  host.addEventListener('glkvm-touch-frame',event=>{
    const request=event.detail;
    if(typeof request?.begin!=='boolean') return;
    const ready=sessionReady && pageActive && !loginBlocked && !document.hidden && !raw &&
      !dockDrag && bounds && (practice || !loginVisible());
    if(request.begin) {
      if(!ready || !shield.hidden) return;
      cancelHold();
      cancelGesture();
      stopExternal();
      releasePad();
      shield.hidden=false;
      host.style.opacity='0';
      frameTimer=setTimeout(restoreFrame,2500);
    } else {
      if(shield.hidden) return;
      restoreFrame();
      if(!ready) return;
    }
    request.bounds=[bounds.x,bounds.y,bounds.width,bounds.height];
  });
  addEventListener('resize',restoreFrame);
  addEventListener('blur',restoreFrame);
  host.addEventListener('glkvm-touch-back',event=>{
    if(editor){event.preventDefault();closeTrim();return;}
    // Leave login screens, full web mode and an unobstructed desktop to native navigation.
    if(!sessionReady || !pageActive || loginBlocked || document.hidden || raw) return;
    if(panel.hidden && keyboard.hidden && external.hidden && pad.hidden) return;
    event.preventDefault();
    cancelGesture();
    releasePad();
    if(!panel.hidden) {
      if(['触控设置','手势帮助'].includes(panel.dataset.title)) openPanel('更多操作');
      else {
        panel.hidden=true;
        refreshStatus=null;
        layout();
      }
    } else if(!keyboard.hidden) {
      closeKeyboard();
      layout();
    } else if(!external.hidden) stopExternal();
    else if(!extra.hidden) fold.click();
    else hidePad();
  });

  function loginVisible() {
    for(const field of inputs) {
      // The form's show-password switch often changes the same input to text.
      if(field.type==='password') passwordFields.add(field);
      if(!field.matches(loginSelector) && !(field.type==='text' && passwordFields.has(field))) continue;
      if(field===document.activeElement) return true;
      const r=field.getBoundingClientRect();
      if(r.width<2 || r.height<2 || r.bottom<=0 || r.top>=innerHeight ||
         r.right<=0 || r.left>=innerWidth) continue;
      const style=getComputedStyle(field);
      if(style.visibility==='hidden' || style.visibility==='collapse') continue;
      let visible=true;
      for(let node=field;node;node=node.parentElement) {
        if(getComputedStyle(node).opacity==='0') {visible=false;break;}
      }
      if(visible) return true;
    }
    return false;
  }
  function checkLogin() {
    if(practice || !pageActive || document.hidden) return;
    if(loginVisible()) {
      clearTimeout(resumeTimer);
      resumeTimer=null;
      if(loginBlocked) return;
      loginBlocked=true;
      if(sessionReady) {
        reset();
        send('hide');
      }
    } else if(loginBlocked && !resumeTimer) {
      // Allow the bridge's 550 ms scan to discard a removed desktop, and
      // keep controls off between consecutive login and verification forms.
      resumeTimer=setTimeout(()=>{
        resumeTimer=null;
        if(!pageActive || document.hidden || loginVisible()) return;
        loginBlocked=false;
        if(latestGeometry) {
          id=latestGeometry.id;
          send('hide'); // clear retries suppressed while login was active
          showDesktop(latestGeometry);
        }
      },650);
    }
  }
  if(!practice) {
    checkLogin();
    const observer=new MutationObserver(()=>{
      if(inputs.length || loginBlocked) checkLogin();
    });
    observer.observe(document.documentElement,{subtree:true,childList:true,attributes:true,
      attributeFilter:['type','autocomplete','class','style','hidden']});
    for(const event of ['focusin','focusout','transitionend','visibilitychange','scroll']) {
      document.addEventListener(event,checkLogin,true);
    }
    addEventListener('resize',checkLogin);
  }
  function reset() {
    editor?.remove();editor=trim=reported=null;
    fitDesktop(false);
    restoreFrame();
    stopExternal();
    cancelGesture();releasePad();
    sessionReady=false;
    pointerDirty=false;
    topTools.classList.remove('placed');
    refreshStatus=null;
    channel=null;
    rtt=null;
    activeSocket=null;
    clearTimeout(foldTimer);
    pad.hidden=panel.hidden=true;
    closeKeyboard();
    host.style.display='none';
  }
  addEventListener('resize',layout);
  function suspendControls() {stopExternal();cancelGesture();releasePad();closeKeyboard();layout();}
  addEventListener('blur',suspendControls);
  document.addEventListener('visibilitychange',()=>{if(document.hidden) suspendControls();});
  addEventListener('pagehide',()=>{
    pageActive=false;
    latestGeometry=null;
    clearTimeout(resumeTimer);
    resumeTimer=null;
    reset();
  });
  addEventListener('pageshow',e=>{if(e.persisted) {pageActive=true;checkLogin();}});
  addEventListener('online',()=>{
    if(channel!=='connected' && channel!=='connecting') restartInput();
  });
  function showDesktop(message) {
    const next=message.bounds;
    if((trim||editor)&&(id!==message.id || resolution?.width!==message.source?.width ||
       resolution?.height!==message.source?.height || ['x','y','width','height'].some(k=>Math.abs(reported[k]-next[k])>.0001))){
      editor?.remove();editor=trim=null;
    }
    reported=next;
    id=message.id;bounds=trim||reported;resolution=message.source;
    refreshStatus?.();
    host.style.display='block';
    if(!sessionReady) {
      sessionReady=true;
      scheduleFold();
      if(!raw) { send('native');send('show'); }
      x=bounds.x+bounds.width/2;y=bounds.y+bounds.height/2;
    }
    layout();
  }
  function receive(message) {
    if(!pageActive) return;
    if(message.hidStatus!==undefined) {
      // Never split a held chord between the webpage and the HID socket.
      if((channel==='connected')!==(message.hidStatus==='connected')) {
        cancelHold();
        resetWheel();
        if(heldUsages.size) stopExternal();
      }
      channel=message.hidStatus;
      if(channel!=='connected') rtt=null;
      refreshStatus?.();
      return;
    }
    if(message.ready===false) {latestGeometry=null;reset();return;}
    if(!message.ready || !message.bounds) return;
    latestGeometry=message;
    checkLogin();
    if(!loginBlocked) showDesktop(message);
  }
  receive.surface=(el,report)=>{
    if(surface!==el) fitDesktop(false);
    surface=el;
    reportSurface=report;
  };
  installBridge(receive,InputSocket,InputKeyEvent);
}

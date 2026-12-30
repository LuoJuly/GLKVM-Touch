// Optional Chromium tests. Run with node --test Tests/mobile-console.test.cjs
// and Playwright on NODE_PATH. Set CHROME_CHANNEL=msedge to use installed Edge.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const read = name => fs.readFileSync(path.join(__dirname, '..', name), 'utf8');
const url = 'https://appassets.androidplatform.net/practice.html';
const controls = read('shared/console.js');
const backScript = read('shared/console-back.js');
const frameScript = read('shared/console-frame.js');
const practice = read('App/Resources/practice.html');
// Mirror ConsoleAssets.adapt for the practice page only. No Android build or live account required.
const bridge = read('App/Resources/bridge.js')
  .replace('window.webkit.messageHandlers.touchSurface', '({postMessage:receive,surface:receive.surface})')
  .replace('false /* allowLocal */', 'true')
  .replace('false /* allowHID */', 'true')
  .replace("const local = location.protocol === 'file:' && location.pathname.endsWith('/practice.html');",
           'const local = true;');
const inject = (approved = url) => '(' + controls + '\n)(' + JSON.stringify(approved) +
  ',true,function(receive,WebSocket,KeyboardEvent){\n' + bridge + '\n});';

test('practice injection composes the current control and bridge assets', () => {
  assert.match(bridge, /const local = true;/);
  assert.doesNotMatch(bridge, /window\.webkit\.messageHandlers|\/\* allow(?:Local|HID) \*\//);
  assert.doesNotThrow(() => new Function(inject()));
});

let chromium;
try { ({ chromium } = require('playwright')); }
catch (error) {
  if (error.code !== 'MODULE_NOT_FOUND' || process.env.CHROME_CHANNEL) throw error;
}

test('Android WebView controls on the intercepted practice page', {
  skip: chromium ? false : 'Playwright is optional. Add it to NODE_PATH to run mobile interaction tests.'
}, async t => {
  const browser = await chromium.launch({
    channel: process.env.CHROME_CHANNEL || undefined, headless: true,
    args: ['--disable-background-networking', '--disable-component-update', '--host-resolver-rules=MAP * ~NOTFOUND']
  });
  t.after(() => browser.close());

  async function setup(t, width = 390, height = 790, remote = false) {
    const target=remote ? 'https://sample.local/' : url;
    const install=remote ? approved=> '(' + controls + '\n)(' + JSON.stringify(approved || target) +
      ',false,function(receive,WebSocket,KeyboardEvent){\n' + bridge.replace('const local = true;', 'const local = false;') + '\n});' : inject;
    const page = await browser.newPage({viewport: {width, height}, isMobile: true, hasTouch: true,
      serviceWorkers: 'block'});
    const errors = [];
    t.after(async () => {
      await page.close();
      assert.deepEqual(errors, []);
    });
    page.on('pageerror', error => errors.push(error.message));
    page.on('websocket', ws => errors.push('Unexpected WebSocket ' + ws.url()));
    await page.route('**/*', route => {
      if (route.request().url() !== target) {
        errors.push('Unexpected request ' + route.request().url());
        return route.abort();
      }
      const login=remote==='login' ? '<form style="position:fixed;top:45px;left:20px"><input type="password"></form>':'';
      const body=remote ? '<meta name="viewport" content="width=device-width"><body style="margin:0"><canvas id="stream-canvas" width="1280" height="720" style="width:100%"></canvas>'+login : practice;
      return route.fulfill({contentType: 'text/html; charset=utf-8', body,
        headers: {'Content-Security-Policy': "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:"}});
    });
    await page.addInitScript(() => {
      const attach = Element.prototype.attachShadow;
      Element.prototype.attachShadow = function(options) {
        const root = attach.call(this, options);
        if (this.id === 'glkvm-touch-ui') window.controls = root;
        return root;
      };
    });
    if(remote) await page.addInitScript(()=>{
      // Keep a controllable socket double inside this test page. Both the
      // resource interceptor and CSP continue to deny live network access.
      window.sockets=[];
      window.WebSocket=class TestSocket extends EventTarget {
        static CONNECTING=0;
        constructor(url){
          super();
          this.url=url;
          this.readyState=0;
          this.sent=[];
          sockets.push(this);
        }
        open(){
          this.readyState=1;
          this.dispatchEvent(new Event('open'));
          this.onopen?.();
        }
        send(value){this.sent.push(JSON.parse(value));}
        receive(type){
          const event=new MessageEvent('message',{data:JSON.stringify({event_type:type})});
          this.dispatchEvent(event);
          this.onmessage?.(event);
        }
        close(){
          if(this.readyState===3) return;
          this.readyState=3;
          this.dispatchEvent(new Event('close'));
          this.onclose?.();
        }
      };
      window.originalSocket=window.WebSocket;
    });
    await page.goto(target);
    if(remote==='unsupported') await page.evaluate(()=>{window.WebSocket=undefined;});
    await page.evaluate(install(target + '#stale'));
    assert.equal(await page.locator('#glkvm-touch-ui').count(), 0);
    if(remote==='spa') {
      await page.evaluate(()=>history.replaceState(null,'','/console?view=remote#desktop'));
      await page.evaluate(install(target));
      assert.equal(await page.locator('#glkvm-touch-ui').count(),0);
      assert.equal(await page.evaluate(()=>sockets.length),0);
    }
    await page.evaluate(install(page.url()));
    await page.evaluate(install(page.url()));
    assert.equal(await page.locator('#glkvm-touch-ui').count(), 1);
    if(remote==='login') {
      assert.equal(await page.evaluate(()=>controls.host.style.display),'none');
      assert.equal(await page.evaluate(()=>sockets.length),0);
      await page.locator('input').tap({timeout:1500});
      await page.keyboard.type('local-test');
      assert.equal(await page.locator('input').inputValue(),'local-test');
      await page.evaluate(()=>{const field=document.querySelector('input');field.blur();field.type='text';});
      await page.waitForTimeout(750);
      assert.equal(await page.evaluate(()=>sockets.length),0);
      await page.evaluate(()=>document.querySelector('form').hidden=true);
    }
    await page.waitForFunction(() => window.controls?.host.style.display === 'block', null, {timeout: 3000});
    await page.evaluate(() => {
      const send = window.touchInput;
      window.commands = [];
      window.touchInput = (id, cmd) => { window.commands.push(cmd); return send(id, cmd); };
    });
    const client = await page.context().newCDPSession(page);
    const touch = (type, ...points) => client.send('Input.dispatchTouchEvent', {
      type: 'touch' + type, touchPoints: points.map(([x, y, r = 4], id) =>
        ({x, y, radiusX: r, radiusY: r, id, force: 0.7}))
    });
    const center = name => page.evaluate(label => {
      const root = window.controls;
      const el = [...root.querySelectorAll('button')].find(b => b.getAttribute('aria-label') === label && b.offsetWidth);
      if (!el) throw Error('Missing button ' + label);
      const rect = el.getBoundingClientRect();
      const x = rect.x + rect.width / 2, y = rect.y + rect.height / 2;
      if (!el.contains(root.elementFromPoint(x, y))) throw Error('Covered button ' + label);
      return [x, y];
    }, name);
    return {
      page, center, touch, back: () => page.evaluate(backScript),
      frame: begin=>page.evaluate(frameScript+'('+begin+')'),
      wheel: (...events) => page.evaluate(events=>{
        const surface=controls.querySelector('.touch');
        for(const [deltaX,deltaY,deltaMode=0] of events) {
          surface.dispatchEvent(new WheelEvent('wheel',{clientX:115,clientY:120,deltaX,deltaY,deltaMode,cancelable:true}));
        }
      },events),
      tap: async name => page.touchscreen.tap(...await center(name)),
      log: () => page.evaluate(() => window.commands.splice(0)),
      result: () => page.evaluate(() => document.body.dataset.result)
    };
  }

  await t.test('capture suppresses overlays and input, then restores the expanded mouse and keyboard',async t=>{
    const {page,tap,center,frame,log}=await setup(t);
    await tap('虚拟鼠标');await tap('展开鼠标');await tap('远程键盘');
    const region=await frame(true);
    assert.equal(region.length,4);
    assert.ok(region[0]>=0 && region[1]>=0 && region[2]>0 && region[3]>0);
    assert.equal(await page.evaluate(()=>getComputedStyle(controls.host).opacity),'0');
    await page.touchscreen.tap(100,140);
    assert.deepEqual(await log(),[]);
    assert.deepEqual(await frame(false),region);
    assert.equal(await page.evaluate(()=>getComputedStyle(controls.host).opacity),'1');
    await center('L');await tap('a');
    assert.deepEqual(await log(),[{op:'keys',codes:['KeyA']}]);
    assert.equal(await frame(false),null);
  });

  await t.test('capture rejects the full webpage, changed viewports and returning login screens',async t=>{
    const {page,tap,frame}=await setup(t,390,790,true);
    await tap('更多操作');await tap('显示完整网页');
    assert.equal(await frame(true),null);
    await tap('返回触控');
    const rect=await frame(true);
    assert.equal(rect[0],0);
    assert.ok(Math.abs(rect[2]-1)<.001 && Math.abs(rect[3]*790-390*9/16)<1);
    await page.setViewportSize({width:420,height:820});
    await page.waitForFunction(()=>controls.host.style.opacity!=='0',null,{timeout:1200});
    assert.equal(await frame(false),null);
    assert.ok(await frame(true));
    await page.evaluate(()=>{
      const field=document.createElement('input');
      field.type='password';
      document.body.append(field);
    });
    assert.equal(await frame(false),null);
    assert.equal(await frame(true),null);
    assert.equal(await page.evaluate(()=>getComputedStyle(controls.host).opacity),'1');
    assert.equal(await page.evaluate(()=>getComputedStyle(controls.host).display),'none');
  });

  await t.test('a lost native capture callback automatically restores the controls',async t=>{
    const {page,frame,tap,log}=await setup(t);
    assert.ok(await frame(true));
    await page.waitForFunction(()=>controls.host.style.opacity!=='0',null,{timeout:4000});
    assert.equal(await frame(false),null);
    await tap('远程键盘');await tap('z');
    assert.deepEqual(await log(),[{op:'keys',codes:['KeyZ']}]);
  });

  await t.test('Back dismisses one layer and releases a drag without clicking the desktop', async t => {
    const {back, tap, touch, center, log} = await setup(t);
    assert.equal(await back(),false);
    await tap('虚拟鼠标'); await tap('展开鼠标'); await tap('远程键盘');
    await tap('Ctrl');
    assert.equal(await back(),true);
    await touch('Start',await center('L'));
    assert.equal(await back(),true);
    await touch('End');
    await center('展开鼠标');
    assert.deepEqual(await log(),[{op:'down',button:0},{op:'up'}]);
    assert.equal(await back(),true);
    await center('虚拟鼠标');
    assert.equal(await back(),false);
    await tap('远程键盘'); await tap('a');
    assert.deepEqual(await log(),[{op:'keys',codes:['KeyA']}]);
  });

  await t.test('Back returns to More, closes status and stops external keyboard capture',async t=>{
    const {page,back,tap,log}=await setup(t);
    await tap('更多操作'); await tap('触控设置');
    assert.equal(await back(),true);
    await tap('手势帮助');
    assert.equal(await back(),true);
    assert.equal(await back(),true);
    assert.equal(await back(),false);
    await tap('连接状态');
    assert.equal(await back(),true);
    await tap('更多操作'); await tap('外接键盘');
    await page.keyboard.down('ControlLeft');
    assert.equal(await back(),true);
    await page.keyboard.up('ControlLeft'); await page.keyboard.press('a');
    assert.deepEqual(await log(),[{op:'keyDown',button:224},{op:'keyUp',button:224}]);
    assert.equal(await back(),false);
  });

  await t.test('Back leaves full web mode and login forms to native navigation',async t=>{
    const {page,back,tap}=await setup(t,390,790,true);
    await tap('更多操作'); await tap('显示完整网页');
    assert.equal(await back(),false);
    await tap('返回触控'); await tap('远程键盘');
    await page.evaluate(()=>{
      const field=document.createElement('input');
      field.type='password';
      document.body.append(field);
    });
    await page.waitForFunction(()=>controls.host.style.display==='none',null,{timeout:2500});
    assert.equal(await back(),false);
  });

  await t.test('all 26 letter keys have equal geometry and clear tap targets after rotation', async t => {
    const {page, tap, log} = await setup(t);
    await tap('远程键盘');
    for (const [width, height] of [[390, 790], [320, 568], [790, 340], [1024, 768]]) {
      await page.setViewportSize({width, height});
      const rows = await page.evaluate(() => [...window.controls.querySelectorAll('.row.letters')].map(row =>
        [...row.children].map(b => {
          const r = b.getBoundingClientRect();
          return {width: r.width, height: r.height, label: b.textContent, hit: b.contains(
            window.controls.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2))};
        })));
      assert.deepEqual(rows.map(row => row.map(k => k.label).join('')), ['qwertyuiop', 'asdfghjkl', 'zxcvbnm']);
      const first = rows[0][0];
      assert.ok(first.width > 20 && first.height >= 30);
      for (const key of rows.flat()) {
        assert.ok(key.hit, 'Occluded ' + key.label + ' at ' + width + '×' + height);
        assert.ok(Math.abs(key.width - first.width) < 0.5 && Math.abs(key.height - first.height) < 0.5);
      }
      await tap('z');
      assert.deepEqual(await log(), [{op:'keys', codes:['KeyZ']}]);
    }
  });

  await t.test('install after a same-document route change keeps one console and one HID channel',async t=>{
    const {page,tap}=await setup(t,390,790,'spa');
    await page.evaluate(()=>{
      sockets[0].open();sockets[0].receive('pong');
      history.pushState(null,'','/active#desktop');
      window.dispatchEvent(new Event('resize'));
    });
    await tap('远程键盘');await tap('a');
    assert.equal(await page.locator('#glkvm-touch-ui').count(),1);
    assert.equal(await page.evaluate(()=>sockets.length),1);
    assert.deepEqual(await page.evaluate(()=>sockets[0].sent.filter(p=>p.event_type==='key')
      .map(p=>[p.event.key,p.event.state])),[['KeyA',true],['KeyA',false]]);
  });

  await t.test('a login form above a stream-sized canvas delays controls and socket until dismissed',async t=>{
    const {page,tap,log}=await setup(t,390,790,'login');
    assert.equal(await page.evaluate(()=>sockets.length),1);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    await tap('远程键盘');await tap('a');
    assert.deepEqual(await log(),[{op:'keys',codes:['KeyA']}]);
  });

  await t.test('returning login releases a drag, suspends input and reopens one session after sign-in',async t=>{
    const {page}=await setup(t,390,790,true);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    await page.mouse.move(120,90);await page.mouse.down();
    await page.evaluate(()=>{
      const field=document.createElement('input');
      field.autocomplete='one-time-code';
      field.style='position:fixed;left:10px;top:60px';
      document.body.appendChild(field);
    });
    await page.waitForFunction(()=>controls.host.style.display==='none',null,{timeout:1500});
    await page.mouse.up();
    assert.deepEqual(await page.evaluate(()=>sockets[0].sent.filter(m=>m.event_type==='mouse_button')
      .map(m=>m.event.state)),[true,false]);
    await page.locator('input').tap({timeout:1500});
    await page.keyboard.type('1234');
    await page.waitForTimeout(650);
    assert.deepEqual(await page.evaluate(()=>sockets.map(s=>s.readyState)),[3]);
    await page.evaluate(()=>document.querySelector('input').remove());
    await page.waitForFunction(()=>controls.host.style.display==='block',null,{timeout:2000});
    assert.deepEqual(await page.evaluate(()=>sockets.map(s=>s.readyState)),[3,0]);
    await page.evaluate(()=>{sockets[1].open();sockets[1].receive('pong');});
    await page.touchscreen.tap(120,95);
    assert.deepEqual(await page.evaluate(()=>sockets[1].sent.filter(m=>m.event_type==='mouse_button')
      .map(m=>m.event.state)),[true,false]);
  });

  await t.test('missing WebSocket support still exposes webpage controls',async t=>{
    const {page,tap}=await setup(t,390,790,'unsupported');
    await tap('连接状态');
    await tap('重新连接输入');
    assert.equal(await page.evaluate(()=>controls.querySelector('.info span[data-state=fallback]').textContent),'网页事件');
    assert.equal(await page.evaluate(()=>sockets.length),0);
  });

  await t.test('live status follows the HID handshake, fallback and in-place retry', async t=>{
    const {page,tap}=await setup(t,390,790,true);
    const rows=()=>page.evaluate(()=>[...controls.querySelectorAll('.info span')].map(el=>el.textContent));
    assert.equal(await page.evaluate(()=>WebSocket===originalSocket),true);
    assert.deepEqual(await page.evaluate(()=>sockets.map(s=>s.url)),['wss://sample.local/api/ws?stream=false']);
    await tap('连接状态');
    assert.deepEqual(await rows(),['1280 × 720','正在连接','—','sample.local']);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('loop');});
    assert.deepEqual((await rows()).slice(1,3),['WebSocket','—']);
    await page.evaluate(()=>sockets[0].receive('pong'));
    assert.match((await rows())[2],/^\d+ ms$/);
    await page.evaluate(()=>{
      const ping=JSON.stringify({event_type:'ping',event:{}});
      sockets[0].send(ping);
      sockets[0].receive('loop');
      sockets[0].send(ping);
    });
    assert.equal((await rows())[2],'—');
    await page.evaluate(()=>sockets[0].close());
    assert.deepEqual((await rows()).slice(1,3),['网页事件','—']);
    await tap('重新连接输入');
    assert.equal((await rows())[1],'正在连接');
    await page.evaluate(()=>{sockets[1].open();sockets[1].receive('pong');});
    assert.equal((await rows())[1],'WebSocket');
    await tap('关闭');
    await page.touchscreen.tap(80,70);
    await tap('远程键盘'); await tap('a');
    assert.deepEqual(await page.evaluate(()=>sockets[1].sent.filter(p=>['key','mouse_button'].includes(p.event_type))
      .map(p=>[p.event.key||p.event.button,p.event.state])),[['left',true],['left',false],['KeyA',true],['KeyA',false]]);
    assert.equal(await page.evaluate(()=>sockets.length),2);
  });

  await t.test('a stalled WebSocket upgrade times out, network recovery skips delays, full webpage pauses the bridge',async t=>{
    const {page,tap}=await setup(t,390,790,true);
    await tap('连接状态');
    await page.waitForFunction(()=>sockets[0].readyState===3,null,{timeout:10000});
    await page.evaluate(()=>window.dispatchEvent(new Event('online')));
    assert.equal(await page.evaluate(()=>sockets.length),2);
    await page.evaluate(()=>{sockets[1].open();sockets[1].receive('pong');window.dispatchEvent(new Event('online'));});
    await tap('关闭');await tap('更多操作');await tap('显示完整网页');
    await page.waitForTimeout(1350);
    assert.deepEqual(await page.evaluate(()=>sockets.map(s=>s.readyState)),[3,3]);
    await tap('返回触控');
    assert.deepEqual(await page.evaluate(()=>sockets.map(s=>s.readyState)),[3,3,0]);
  });

  await t.test('modifier, long-press digit, shortcut and arrow tabs release their keys', async t => {
    const {tap, center, touch, page, log, result} = await setup(t);
    await tap('远程键盘');
    await tap('Ctrl'); await tap('c');
    assert.equal(await result(), 'Ctrl + c');
    await tap('b');
    await touch('Start', await center('2'));
    await page.waitForFunction(() => window.controls.querySelector('[aria-label="2"]').firstChild.nodeValue === '@',
      null, {timeout: 2000});
    assert.equal(await page.evaluate(() => window.commands.length), 2);
    await touch('End');
    await tap('快捷键'); await tap('Ctrl+Alt+Del');
    await tap('功能键'); await tap('←');
    await tap('数字'); await tap('0');
    assert.deepEqual((await log()).map(c => c.codes), [['ControlLeft','KeyC'], ['KeyB'], ['ShiftLeft','Digit2'],
      ['ControlLeft','AltLeft','Delete'], ['ArrowLeft'], ['Digit0']]);
  });

  await t.test('Backspace and arrows repeat full HID strokes, stop on release or slide off and never double tap',async t=>{
    const {page,tap,touch,center,log}=await setup(t,390,790,true);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    await tap('远程键盘');
    await tap('⌫');
    assert.deepEqual(await log(),[{op:'keys',codes:['Backspace']}]);
    const strokes=()=>page.evaluate(()=>sockets[0].sent.filter(m=>m.event_type==='key')
      .map(m=>[m.event.key,m.event.state]));
    for(const [label,code] of [['⌫','Backspace'],['↓','ArrowDown']]) {
      if(label==='↓') await tap('功能键');
      const start=(await strokes()).length;
      await touch('Start',await center(label));
      await page.waitForFunction(()=>commands.length>=3,null,{timeout:2000});
      if(label==='↓') {
        await touch('Move',await center('←'));
        const afterSlide=await page.evaluate(()=>commands.length);
        await page.waitForTimeout(220);
        assert.equal(await page.evaluate(()=>commands.length),afterSlide);
      }
      await page.evaluate(()=>{
        window.addEventListener('pointerup',()=>{window.atStop=commands.length;},{once:true,capture:true});
      });
      await touch('End');
      await page.waitForTimeout(210);
      const atStop=await page.evaluate(()=>window.atStop);
      const commands=await log();
      assert.equal(commands.length,atStop);
      assert.deepEqual(commands,Array(atStop).fill({op:'keys',codes:[code]}));
      assert.deepEqual((await strokes()).slice(start),Array(atStop).fill([[code,true],[code,false]]).flat());
    }
  });

  await t.test('a very long Backspace hold stops at 50 and the next tap starts fresh',async t=>{
    const {page,tap,touch,center,log}=await setup(t);
    await tap('远程键盘');
    await touch('Start',await center('⌫'));
    await page.waitForFunction(()=>commands.length>=50,null,{timeout:8500});
    await page.waitForTimeout(300);
    await touch('End');
    assert.deepEqual(await log(),Array(50).fill({op:'keys',codes:['Backspace']}));
    await tap('⌫');
    assert.deepEqual(await log(),[{op:'keys',codes:['Backspace']}]);
  });

  await t.test('modified Backspace stays single-shot and a palm or second contact aborts a hold',async t=>{
    const {page,tap,touch,center,log}=await setup(t);
    await tap('远程键盘');await tap('Ctrl');
    const pos=await center('⌫');
    await touch('Start',pos);
    await page.waitForTimeout(640);
    assert.deepEqual(await log(),[]);
    await touch('End');
    assert.deepEqual(await log(),[{op:'keys',codes:['ControlLeft','Backspace']}]);
    await touch('Start',[...pos,55]);await touch('End');
    await touch('Start',pos);
    await touch('Start',pos,await center('1'));
    await page.waitForTimeout(600);
    await touch('End');
    assert.deepEqual(await log(),[]);
    await tap('数字'); await tap('⌫');
    assert.deepEqual(await log(),[{op:'keys',codes:['Backspace']}]);
  });

  await t.test('Back, blur and HID loss cancel repeat without leaking keystrokes to a new route',async t=>{
    const {page,tap,back,touch,center,log}=await setup(t,390,790,true);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    for(const action of ['back','blur','disconnect']) {
      await tap('远程键盘');await tap('符号');
      await touch('Start',await center('→'));
      await page.waitForFunction(()=>commands.length>=2,null,{timeout:2000});
      if(action==='back') assert.equal(await back(),true);
      if(action==='blur') await page.evaluate(()=>window.dispatchEvent(new Event('blur')));
      if(action==='disconnect') await page.evaluate(()=>sockets[0].close());
      const sent=await log();
      assert.ok(sent.length>=2 && sent.every(c=>c.codes?.[0]==='ArrowRight'));
      await page.waitForTimeout(200);
      await touch('End');
      assert.deepEqual(await log(),[]);
    }
  });

  await t.test('US punctuation and shifted digits have printable fallback keys and keep the letter layout height',async t=>{
    const {page,tap,log}=await setup(t,320,568);
    await tap('远程键盘');
    const height=()=>page.evaluate(()=>controls.querySelector('.keyboard').offsetHeight);
    const pcHeight=await height();
    await tap('符号');
    assert.ok(Math.abs((await height())-pcHeight)<=1);
    await page.evaluate(()=>{
      window.typed=[];
      document.addEventListener('keydown',e=>{if(e.key!=='Shift') typed.push(e.key);});
    });
    const normal="1234567890\x60-=\\[];',./", shifted='!@#$%^&*()~_+|{}:"<>?';
    for(const ch of normal) {
      await tap(ch);
      await tap('Shift'); await tap(ch);
    }
    const expected=[...normal].flatMap((ch,i)=>[ch,shifted[i]]);
    assert.deepEqual(await page.evaluate(()=>typed),expected);
    assert.equal((await log()).length,expected.length);
    await page.setViewportSize({width:790,height:340});
    await tap('Ctrl'); await tap('Shift'); await tap(']');
    await tap('/');
    assert.deepEqual((await log()).map(c=>c.codes),[['ControlLeft','ShiftLeft','BracketRight'],['Slash']]);
  });

  await t.test('symbol hold previews before release, slide off cancels and HID releases in reverse order',async t=>{
    const {page,tap,touch,center,log}=await setup(t,390,790,true);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    await tap('远程键盘'); await tap('符号');
    const preview=async()=>{
      await touch('Start',await center(';'));
      await page.waitForFunction(()=>controls.querySelector('[aria-label=";"]').firstChild.nodeValue===':',null,{timeout:1500});
    };
    await preview();
    assert.deepEqual(await log(),[]);
    await touch('Move',await center('/')); await touch('End');
    assert.deepEqual(await log(),[]);
    await preview(); await touch('End');
    assert.deepEqual(await log(),[{op:'keys',codes:['ShiftLeft','Semicolon']}]);
    assert.deepEqual(await page.evaluate(()=>sockets[0].sent.filter(m=>m.event_type==='key')
      .map(m=>[m.event.key,m.event.state])),[['ShiftLeft',true],['Semicolon',true],['Semicolon',false],['ShiftLeft',false]]);
  });

  await t.test('a cancelled long press restores the digit and sends no hidden shortcut', async t => {
    const {page, tap, touch, center, log} = await setup(t);
    await tap('远程键盘');
    await touch('Start', await center('1'));
    await page.waitForFunction(() => window.controls.querySelector('[aria-label="1"]').firstChild.nodeValue === '!',
      null, {timeout: 2000});
    await touch('Cancel');
    assert.deepEqual(await log(), []);
    assert.equal(await page.evaluate(() => window.controls.querySelector('[aria-label="1"]').firstChild.nodeValue), '1');
    await tap('1');
    assert.deepEqual(await log(), [{op:'keys', codes:['Digit1']}]);
  });

  await t.test('closing the keyboard from its side button clears uncommitted modifiers', async t => {
    const {tap, log} = await setup(t);
    await tap('远程键盘'); await tap('Ctrl');
    await tap('远程键盘'); await tap('远程键盘'); await tap('a');
    assert.deepEqual(await log(), [{op:'keys', codes:['KeyA']}]);
    await tap('Alt'); await tap('更多操作'); await tap('关闭');
    await tap('远程键盘'); await tap('b');
    assert.deepEqual(await log(), [{op:'keys', codes:['KeyB']}]);
  });

  await t.test('leaving the page cancels an uncommitted long-press digit', async t => {
    const {page, tap, touch, center, log} = await setup(t);
    await tap('远程键盘');
    await touch('Start', await center('3'));
    await page.evaluate(() => dispatchEvent(new Event('pagehide')));
    await page.waitForTimeout(525);
    // A synthetic pagehide leaves this document alive, so the practice bridge may rescan it.
    assert.deepEqual((await log()).filter(c => c.op === 'keys'), []);
    assert.equal(await page.evaluate(() => window.controls.querySelector('.keyboard').hidden), true);
  });

  await t.test('keyboard and expanded mouse do not block letter keys on a short landscape screen', async t => {
    const {page, tap, center, log, result} = await setup(t, 790, 340);
    await tap('虚拟鼠标'); await tap('展开鼠标'); await tap('远程键盘');
    const blocked = await page.evaluate(() => [...window.controls.querySelectorAll('.row.letters button')]
      .filter(el => {
        const r = el.getBoundingClientRect();
        return !el.contains(window.controls.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2));
      }).map(b => b.textContent));
    assert.deepEqual(blocked, []);
    for (const name of ['o', 'p', 'm']) await tap(name);
    assert.deepEqual((await log()).map(c => c.codes), [['KeyO'],['KeyP'],['KeyM']]);
    for (const name of ['L', '滚轮', '移动指针', '关闭鼠标']) await center(name);
    assert.equal(await page.evaluate(() => {
      const wheel = window.controls.querySelector('.wheel');
      const ink = getComputedStyle(wheel.querySelector('path')).stroke;
      return ink === getComputedStyle(wheel).color && ink !== 'rgb(255, 255, 255)';
    }), true);
    await tap('R');
    assert.equal(await result(), '右键成功');
  });

  await t.test('more actions stay accessible with expanded mouse', async t => {
    const {tap, log} = await setup(t);
    await tap('虚拟鼠标'); await tap('展开鼠标'); await tap('更多操作');
    await tap('指针复位');
    assert.deepEqual(await log(), [{op:'point', x:0.5, y:0.5}]);
  });

  await t.test('toolbar, locking and trackpad move independently of direct tap position', async t => {
    const {page, tap, touch, log} = await setup(t);
    await tap('收起工具栏');
    assert.equal(await page.evaluate(() => window.controls.querySelector('.rail div:last-child button').hidden), true);
    await tap('展开工具栏');
    await tap('锁定触控');
    assert.equal(await page.evaluate(() => window.controls.querySelector('[aria-label="虚拟鼠标"]').hidden), true);
    await tap('解锁触控');
    await tap('更多操作'); await tap('触控设置'); await tap('直接触摸 · 切换为触控板'); await tap('关闭');
    assert.equal(await page.evaluate(() => window.controls.querySelector('.arrow').hidden), false);
    await touch('Start', [93,240]); await touch('Move', [128,250]); await touch('End');
    const points = (await log()).filter(c => c.op === 'point');
    assert.ok(Math.abs(points.at(-1).x * 390 - 230) < 1);
    await page.touchscreen.tap(85, 205);
    assert.deepEqual((await log()).map(c => c.op), ['down','up']);
  });

  await t.test('external keyboard is opt-in, allows touch and sends one press per held key',async t=>{
    const {page,tap,log,result}=await setup(t);
    await page.keyboard.press('b');
    assert.deepEqual(await log(),[]);
    await tap('更多操作'); await tap('外接键盘');
    await page.keyboard.down('ControlLeft');
    await page.keyboard.down('c'); await page.keyboard.down('c');
    assert.equal(await result(),'Ctrl + c');
    await page.keyboard.up('c'); await page.keyboard.up('ControlLeft');
    assert.deepEqual(await log(),[
      {op:'keyDown',button:224},{op:'keyDown',button:6},{op:'keyUp',button:6},{op:'keyUp',button:224}
    ]);
    await page.touchscreen.tap(120,218);
    await page.keyboard.press('ArrowLeft');
    assert.deepEqual((await log()).map(c=>c.op),['point','down','up','keyDown','keyUp']);
    await tap('停止外接键盘');
    await page.keyboard.press('a');
    assert.deepEqual(await log(),[]);
  });

  await t.test('HID preserves physical positions and releases held keys in reverse on focus loss',async t=>{
    const {page,tap,log}=await setup(t,390,790,true);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    await tap('更多操作');await tap('外接键盘');
    const codes=['KeyZ','Digit0','Backquote','BracketRight','Slash','F12','ArrowRight','Numpad1','Numpad0',
      'NumpadEnter','NumpadDecimal','Home','Delete','Tab'];
    for(const code of codes) await page.keyboard.press(code);
    await page.keyboard.down('ShiftRight'); await page.keyboard.down('KeyA');
    await page.evaluate(()=>window.dispatchEvent(new Event('blur')));
    await page.keyboard.up('KeyA'); await page.keyboard.up('ShiftRight');
    assert.deepEqual(await page.evaluate(()=>sockets[0].sent.filter(m=>m.event_type==='key')
      .map(m=>[m.event.key,m.event.state])),[
        ...codes.flatMap(code=>[[code,true],[code,false]]),
        ['ShiftRight',true],['KeyA',true],['KeyA',false],['ShiftRight',false]
    ]);
    await log();
    await page.keyboard.press('KeyB');
    assert.deepEqual(await log(),[]);
  });

  await t.test('external keyboard stops at page fields, menus and virtual keyboard without forwarding text',async t=>{
    const {page,tap,log}=await setup(t,390,790,true);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    const enable=async()=>{await tap('更多操作');await tap('外接键盘');};
    await enable();
    await page.keyboard.down('AltLeft');
    await page.evaluate(()=>{
      const field=document.createElement('input');
      field.type='password';
      document.body.appendChild(field);
      field.focus();
    });
    await page.keyboard.up('AltLeft'); await page.keyboard.type('local-test');
    assert.deepEqual(await log(),[{op:'keyDown',button:226},{op:'keyUp',button:226},{op:'hide'}]);
    assert.equal(await page.locator('input').inputValue(),'local-test');
    await page.evaluate(()=>document.querySelector('input').remove());
    await page.waitForFunction(()=>controls.host.style.display==='block',null,{timeout:2000});
    await page.evaluate(()=>{sockets[1].open();sockets[1].receive('pong');});
    await log();
    await enable(); await page.keyboard.down('ShiftLeft'); await tap('远程键盘');
    await page.keyboard.up('ShiftLeft'); await tap('a');
    assert.deepEqual(await log(),[{op:'keyDown',button:225},{op:'keyUp',button:225},{op:'keys',codes:['KeyA']}]);
    await tap('收起键盘');await enable();
    await page.keyboard.down('ControlRight'); await tap('更多操作');
    await page.keyboard.up('ControlRight'); await tap('显示完整网页');
    await page.keyboard.press('KeyD');
    assert.deepEqual((await log()).filter(c=>c.op.startsWith('key')),
      [{op:'keyDown',button:228},{op:'keyUp',button:228}]);
  });

  await t.test('external keyboard rejects scripted activation and stops a held chord on input route change',async t=>{
    const {page,tap,log}=await setup(t,390,790,true);
    await tap('更多操作');
    await page.evaluate(()=>controls.querySelector('[aria-label="外接键盘"]').click());
    assert.equal(await page.evaluate(()=>controls.querySelector('.external').hidden),true);
    await tap('外接键盘');
    await page.evaluate(()=>controls.activeElement.dispatchEvent(new KeyboardEvent('keydown',{code:'KeyA'})));
    assert.deepEqual(await log(),[]);
    await page.keyboard.down('ControlLeft');
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    await page.keyboard.press('KeyC'); await page.keyboard.up('ControlLeft');
    assert.equal(await page.evaluate(()=>controls.querySelector('.external').hidden),true);
    assert.deepEqual(await log(),[{op:'keyDown',button:224},{op:'keyUp',button:224}]);
    assert.deepEqual(await page.evaluate(()=>sockets[0].sent.filter(p=>p.event_type==='key')),[]);
  });

  await t.test('external mouse hovers and presses immediately, including short drags and long left holds',async t=>{
    const {page,log,result}=await setup(t);
    await page.mouse.move(94,316);
    const hover=await log();
    assert.equal(hover.at(-1)?.op,'point');
    assert.ok(Math.abs(hover.at(-1).x*390-94)<1 && Math.abs(hover.at(-1).y*790-316)<1);
    await page.mouse.down();
    assert.deepEqual((await log()).at(-1),{op:'down',button:0});
    assert.match(await result(),/已抓住/);
    await page.mouse.move(96,318);
    assert.equal((await log()).at(-1)?.op,'point');
    await page.mouse.move(273,316);
    await page.mouse.up();
    assert.match(await result(),/拖放成功/);
    await log();
    await page.mouse.move(82,210); await page.mouse.down();
    await page.waitForTimeout(590); await page.mouse.up();
    assert.deepEqual((await log()).filter(c=>c.op!=='point'),[{op:'down',button:0},{op:'up'}]);
    await page.mouse.click(82,210,{button:'middle'});
    assert.equal(await result(),'中键成功');
    await page.mouse.click(82,210,{button:'right'});
    assert.equal(await result(),'右键成功');
  });

  await t.test('external mouse sends HID middle and right drag, releases on blur and keeps touch usable',async t=>{
    const {page,log}=await setup(t,390,790,true);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    const packets=()=>page.evaluate(()=>sockets[0].sent.filter(m=>m.event_type==='mouse_button')
      .map(m=>[m.event.button,m.event.state]));
    await page.mouse.move(100,72);
    assert.equal(await page.evaluate(()=>sockets[0].sent.at(-1).event_type),'mouse_move');
    await page.mouse.click(100,72,{button:'middle'});
    await page.mouse.down({button:'right'}); await page.mouse.move(170,100);
    assert.deepEqual(await packets(),[['middle',true],['middle',false],['right',true]]);
    await page.evaluate(()=>window.dispatchEvent(new Event('blur')));
    await page.mouse.up({button:'right'});
    assert.deepEqual(await packets(),[['middle',true],['middle',false],['right',true],['right',false]]);
    await log();
    await page.touchscreen.tap(100,110);
    assert.deepEqual((await log()).map(c=>c.op),['point','down','up']);
  });

  await t.test('external mouse releases its original button when another button is still held',async t=>{
    const {page,log}=await setup(t);
    await page.mouse.move(164,211);
    await page.mouse.down({button:'left'});
    await page.mouse.down({button:'right'});
    await page.mouse.up({button:'left'});
    assert.deepEqual((await log()).filter(c=>c.op!=='point'),[{op:'down',button:0},{op:'up'}]);
    await page.mouse.move(205,215);
    await page.mouse.up({button:'right'});
    assert.deepEqual((await log()).filter(c=>c.op!=='point'),[]);
  });

  await t.test('external wheel targets the mouse, ignores open panels and does not disturb touch drags',async t=>{
    const {page,tap,touch,log}=await setup(t);
    await page.mouse.move(115,220);
    await page.touchscreen.tap(160,320);
    await log();
    await page.mouse.wheel(-120,120);
    await page.waitForFunction(()=>commands.some(c=>c.op==='wheel'),null,{timeout:1200});
    const scrolled=await log();
    assert.deepEqual(scrolled.at(-1),{op:'wheel',x:-120,y:120});
    assert.ok(Math.abs(scrolled.at(-2)?.x*390-115)<1 && Math.abs(scrolled.at(-2)?.y*790-220)<1);
    await tap('更多操作'); await page.mouse.move(30,300); await page.mouse.wheel(0,120);
    await page.waitForTimeout(80);
    assert.deepEqual(await log(),[]);
    await tap('关闭');
    await touch('Start',[94,316]); await touch('Move',[140,316]);
    await page.waitForFunction(()=>commands.some(c=>c.op==='down'),null,{timeout:1200});
    await log();
    await page.mouse.move(155,261); await page.mouse.click(155,261,{button:'right'});
    assert.deepEqual(await log(),[]);
    await touch('End');
    assert.deepEqual(await log(),[{op:'up'}]);
  });

  await t.test('precision scrolling accumulates independent axes before sending complete HID notches',async t=>{
    const {page,wheel,log}=await setup(t,390,790,true);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    await wheel([6,-12],[6,-12],[6,-12]);
    assert.deepEqual(await log(),[]);
    await wheel([6,-12],[24,-2],[240,120],[-120,0],[0,3,1],[0,-1,2],[0,12000],[0,1]);
    const expected=[[0,-1],[1,0],[2,1],[-1,0],[0,1],[0,-8],[0,8]];
    assert.deepEqual((await log()).filter(c=>c.op==='wheel').map(c=>[c.x/120,c.y/120]),expected);
    assert.deepEqual(await page.evaluate(()=>sockets[0].sent.filter(m=>m.event_type==='mouse_wheel')
      .map(m=>m.event.delta.map(d=>[d.x,d.y])[0])),expected);
  });

  await t.test('precision wheel carry does not survive pauses, a menu, blur, direction or route changes',async t=>{
    const {page,tap,wheel,log}=await setup(t,390,790,true);
    await wheel([0,30]);
    await page.waitForTimeout(410);
    await wheel([0,30]);
    await tap('更多操作');await tap('关闭');
    await wheel([0,30]);
    await page.evaluate(()=>window.dispatchEvent(new Event('blur')));
    await wheel([0,30],[0,-30],[0,30]);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    await wheel([0,30]);
    assert.deepEqual(await log(),[]);
    await wheel([0,18]);
    assert.deepEqual((await log()).at(-1),{op:'wheel',x:0,y:120});
  });

  await t.test('scroll speed is shared by the virtual wheel, two fingers and external scrolling',async t=>{
    const {page,tap,touch,center,wheel,log}=await setup(t,320,568);
    const settings=async()=>{await tap('更多操作');await tap('触控设置');};
    await settings();
    const values=()=>page.evaluate(()=>[...controls.querySelectorAll('.setting input')].map(el=>
      [el.getAttribute('aria-label'),el.getAttribute('aria-valuetext')]));
    assert.deepEqual(await values(),[['鼠标不透明度','74%'],['指针速度','1.00×'],['滚动速度','1.00×']]);
    await page.evaluate(()=>controls.querySelector('[aria-label="滚动速度"]').focus());
    await page.keyboard.press('End');
    assert.equal((await values())[2][1],'2.00×');
    await tap('关闭');
    await wheel([0,120]);
    assert.deepEqual((await log()).at(-1),{op:'wheel',x:0,y:240});
    await touch('Start',[62,160],[162,160]);await touch('Move',[62,190],[162,190]);await touch('End');
    assert.deepEqual(await log(),[{op:'wheel',x:0,y:-480}]);
    await tap('虚拟鼠标');await tap('展开鼠标');
    const [x,y]=await center('滚轮');
    await touch('Start',[x,y]);await touch('Move',[x,y+30]);await touch('End');
    assert.deepEqual(await log(),[{op:'wheel',x:0,y:480}]);
    await tap('关闭鼠标');await settings();
    assert.equal((await values())[2][1],'2.00×');
    assert.ok(await page.evaluate(()=>[...controls.querySelectorAll('.setting')].every(el=>el.clientWidth>=el.scrollWidth)));
    await page.evaluate(()=>controls.querySelector('[aria-label="滚动速度"]').focus());
    await page.keyboard.press('Home');await tap('关闭');
    await wheel([0,120],[0,120]);
    assert.deepEqual((await log()).filter(c=>c.op==='wheel'),[{op:'wheel',x:0,y:120}]);
  });

  await t.test('the desktop remains interactive above the PC keyboard', async t => {
    const {page, tap, touch, log, result} = await setup(t);
    await tap('远程键盘');
    await page.touchscreen.tap(115, 180);
    assert.deepEqual((await log()).map(c => c.op), ['point','down','up']);
    await touch('Start', [94, 316]); await touch('Move', [158, 316]);
    await touch('Move', [273, 316]); await touch('End');
    assert.match(await result(), /拖放成功/);
    assert.equal(await page.locator('body').getAttribute('data-held'), 'false');
  });

  await t.test('palm, edge contact and three fingers do not emit a click, a fresh tap does', async t => {
    const {page, touch, log} = await setup(t);
    await touch('Start', [140, 255, 49]); await touch('End');
    await touch('Start', [6, 270, 35]); await touch('End');
    await touch('Start', [80, 260], [150, 260], [210, 260]); await touch('End');
    assert.deepEqual(await log(), []);
    await page.touchscreen.tap(115, 250);
    assert.deepEqual((await log()).map(c => c.op), ['point','down','up']);
    assert.equal(await page.locator('body').getAttribute('data-clicks'), '1');
  });

  await t.test('disabling palm detection applies to desktop and mouse contacts',async t=>{
    const {tap,touch,center,log}=await setup(t);
    await tap('更多操作'); await tap('触控设置'); await tap('防误触 · 已开启'); await tap('关闭');
    await touch('Start',[110,240,50]); await touch('End');
    assert.deepEqual((await log()).map(c=>c.op),['point','down','up']);
    await tap('虚拟鼠标'); await tap('展开鼠标');
    await touch('Start',[...await center('R'),50]); await touch('End');
    assert.deepEqual(await log(),[{op:'down',button:2},{op:'up'}]);
  });

  await t.test('a growing palm cancels a pending tap or releases a held drag exactly once',async t=>{
    const {page,touch,log}=await setup(t);
    await touch('Start',[110,240]);
    await touch('Move',[114,240,49]);
    await touch('End');
    assert.deepEqual(await log(),[]);
    await touch('Start',[110,240]);
    await touch('Move',[155,244]);
    await page.waitForFunction(()=>commands.some(c=>c.op==='down'),null,{timeout:1200});
    assert.deepEqual((await log()).map(c=>c.op),['point','down','point']);
    await touch('Move',[179,244,50]);
    await page.waitForFunction(()=>commands.some(c=>c.op==='up'),null,{timeout:1200});
    assert.deepEqual(await log(),[{op:'up'}]);
    await touch('Move',[200,244]); await touch('End');
    assert.deepEqual(await log(),[]);
    await page.touchscreen.tap(111,240);
    assert.deepEqual((await log()).map(c=>c.op),['point','down','up']);
  });

  await t.test('second contact interrupts a drag and neither remaining finger can re-arm it',async t=>{
    const {page,touch,log}=await setup(t);
    await touch('Start',[120,230]); await touch('Move',[161,230]);
    await page.waitForFunction(()=>commands.some(c=>c.op==='down'),null,{timeout:1200});
    await touch('Start',[161,230],[241,230]);
    await page.waitForFunction(()=>commands.some(c=>c.op==='up'),null,{timeout:1200});
    await touch('Move',[171,270],[250,270]); await touch('End');
    assert.deepEqual((await log()).map(c=>c.op),['point','down','point','up']);
    await page.touchscreen.tap(110,240);
    assert.deepEqual((await log()).map(c=>c.op),['point','down','up']);
  });

  await t.test('two-finger holds, out-and-back and horizontal swipes never become clicks or wheel ticks',async t=>{
    const {page,touch,log}=await setup(t);
    await touch('Start',[90,300],[180,300]);
    await page.waitForTimeout(450); await touch('End');
    await touch('Start',[90,300],[180,300]);
    await touch('Move',[60,300],[210,300]);
    await touch('Move',[90,300],[180,300]); await touch('End');
    await touch('Start',[90,300],[180,300]);
    await touch('Move',[135,320],[225,320]); await touch('End');
    assert.deepEqual(await log(),[]);
    await touch('Start',[90,300],[180,300]); await touch('End');
    const next=await log();
    assert.deepEqual(next.map(c=>c.op),['point','down','up']);
    assert.ok(Math.abs(next[0].x*390-135)<1);
    assert.equal(next[1].button,2);
  });

  await t.test('two-finger tap right-clicks once, scrolling does not click', async t => {
    const {touch, result, log} = await setup(t);
    await touch('Start', [90, 300], [180, 300]); await touch('End');
    assert.equal(await result(), '右键成功');
    assert.deepEqual((await log()).filter(c => c.op === 'down'), [{op:'down', button:2}]);
    await touch('Start', [90, 300], [180, 300]);
    await touch('Move', [90, 345], [180, 345]); await touch('End');
    const commands = await log();
    assert.ok(commands.some(c => c.op === 'wheel' && c.y < 0));
    assert.ok(!commands.some(c => c.op === 'down'));
  });

  await t.test('pinch and three-finger pan affect only the desktop, lock freezes it and restore fits it',async t=>{
    const {page,tap,touch,log}=await setup(t);
    const view=()=>page.evaluate(()=>{
      const r=document.querySelector('canvas').getBoundingClientRect();
      return {width:r.width,left:r.left,restore:!controls.querySelector('.restore').hidden};
    });
    assert.deepEqual(await view(),{width:390,left:0,restore:false});
    await touch('Start',[100,310],[250,310]);
    await touch('Move',[50,310],[300,310]);await touch('End');
    const enlarged=await view();
    assert.ok(enlarged.width>620 && enlarged.restore);
    await touch('Start',[80,260],[140,260],[220,260]);
    await touch('Move',[120,280],[180,280],[260,280]);await touch('End');
    const moved=await view();
    assert.ok(Math.abs(moved.left-enlarged.left-40)<1);
    await tap('锁定触控');
    await touch('Start',[100,310],[250,310]);
    await touch('Move',[50,310],[300,310]);await touch('End');
    assert.deepEqual(await view(),{...moved,restore:false});
    await tap('解锁触控');await tap('恢复');
    assert.deepEqual(await view(),{width:390,left:0,restore:false});
    assert.deepEqual(await log(),[]);
    await page.touchscreen.tap(80,100);
    assert.deepEqual((await log()).map(c=>c.op),['point','down','up']);
  });

  await t.test('zoomed HID clicks use the full remote canvas and full webpage restores its styles',async t=>{
    const {page,tap,touch}=await setup(t,390,790,true);
    await page.evaluate(()=>{sockets[0].open();sockets[0].receive('pong');});
    await touch('Start',[135,100],[235,100]);
    await touch('Move',[85,100],[285,100]);await touch('End');
    const view=()=>page.locator('canvas').boundingBox();
    const rect=await view();
    assert.ok(rect.width>750);
    assert.deepEqual(await page.evaluate(()=>sockets[0].sent.filter(m=>m.event_type.startsWith('mouse_'))),[]);
    await page.touchscreen.tap(112,130);
    const position=await page.evaluate(()=>sockets[0].sent.filter(m=>m.event_type==='mouse_move').at(-1).event.to);
    assert.ok(Math.abs((position.x+32768)/65535-(112-rect.x)/rect.width)<.002);
    assert.ok(Math.abs((position.y+32768)/65535-(130-rect.y)/rect.height)<.002);
    await tap('更多操作');await tap('显示完整网页');
    assert.equal((await view()).width,390);
    assert.equal(await page.evaluate(()=>controls.querySelector('.restore').hidden),true);
  });

  await t.test('left-handed mouse mirrors both rows without swapping physical buttons',async t=>{
    const {page,tap,center,log}=await setup(t,430,880);
    const x=async name=>(await center(name))[0];
    const toggle=async state=>{
      await tap('更多操作');await tap('触控设置');
      await tap('左手模式 · '+state);await tap('关闭');
    };
    await toggle('已关闭');
    await tap('虚拟鼠标');
    assert.ok(await x('关闭鼠标') < await x('展开鼠标'));
    assert.ok(await x('展开鼠标') < await x('移动指针'));
    await tap('展开鼠标');
    assert.ok(await x('滚轮') < await x('R'));
    assert.ok(await x('R') < await x('L'));
    assert.ok(await page.evaluate(()=>controls.querySelector('.pad').getBoundingClientRect().right < innerWidth/2));
    await tap('L');await tap('R');
    assert.deepEqual((await log()).filter(c=>c.op==='down').map(c=>c.button),[0,2]);
    await toggle('已开启');
    assert.ok(await x('L') < await x('R'));
    assert.ok(await x('R') < await x('滚轮'));
    assert.ok(await x('移动指针') < await x('关闭鼠标'));
  });

  await t.test('virtual grip tap clicks at the pointer, cancellation never clicks',async t=>{
    const {tap,touch,center,log}=await setup(t);
    await tap('虚拟鼠标');
    await touch('Start',await center('移动指针'));await touch('Cancel');
    assert.deepEqual(await log(),[]);
    await tap('移动指针');
    assert.deepEqual(await log(),[{op:'point',x:.5,y:.5},{op:'down',button:0},{op:'up'}]);
  });

  await t.test('shortcut grid matches the iOS built-ins and sends physical chords',async t=>{
    const {tap,page,log}=await setup(t);
    await tap('远程键盘');await tap('快捷键');
    const shortcuts=await page.evaluate(()=>[...controls.querySelectorAll('.row button')].map(b=>b.textContent));
    const shelf=read('App/KeyboardShelf.swift').split('enum Entry')[0];
    assert.deepEqual(shortcuts,[...shelf.matchAll(/\("[^"]+", "([^"]+)"\)/g)].map(m=>m[1]));
    await tap('Ctrl+F');await tap('Ctrl+Shift+Esc');await tap('Win+E');
    assert.deepEqual((await log()).map(c=>c.codes),[['ControlLeft','KeyF'],
      ['ControlLeft','ShiftLeft','Escape'],['MetaLeft','KeyE']]);
  });

  await t.test('opposing finger movements do not cause scrolling or a click', async t => {
    const {touch, log} = await setup(t);
    await touch('Start',[125,310],[180,370]);
    await touch('Move',[115,270],[196,410]);
    await touch('End');
    assert.deepEqual(await log(),[]);
  });

  await t.test('lock and mouse drag along the right rail without activating or obscuring the keyboard', async t => {
    const {page, center, touch, tap, log} = await setup(t);
    const [x,y] = await center('虚拟鼠标');
    await touch('Start',[x,y]); await touch('Move',[x-90,y+220]); await touch('End');
    await page.waitForTimeout(190);
    const [newX,newY]=await center('虚拟鼠标');
    assert.equal(x,newX);
    assert.ok(newY>y+170);
    assert.equal(await page.evaluate(()=>window.controls.querySelector('.pad').hidden),true);
    await tap('远程键盘');
    await page.waitForTimeout(190);
    assert.ok((await center('虚拟鼠标'))[1] < (await center('远程键盘'))[1]-42);
    await tap('锁定触控');
    await center('解锁触控');
    assert.deepEqual(await log(),[]);
  });

  await t.test('virtual mouse ignores competing contacts and stops moving on focus loss',async t=>{
    const {page,tap,center,touch,log}=await setup(t);
    await tap('虚拟鼠标'); await tap('展开鼠标');
    const left=await center('L'), right=await center('R');
    await touch('Start',left,right);
    assert.deepEqual(await log(),[{op:'down',button:0}]);
    await page.evaluate(()=>window.dispatchEvent(new Event('blur')));
    assert.deepEqual(await log(),[{op:'up'}]);
    await touch('Move',[left[0]+25,left[1]],right); await touch('End');
    assert.deepEqual(await log(),[]);
    await touch('Start',[...left,50]); await touch('End');
    assert.deepEqual(await log(),[]);
    await touch('Start',await center('移动指针'),[67,170]); await touch('End');
    assert.deepEqual(await log(),[]);
    await page.touchscreen.tap(67,170);
    assert.deepEqual((await log()).map(c=>c.op),['point','down','up']);
  });

  await t.test('expanded mouse, direct desktop tap, held drag, wheel, cancellation and teardown', async t => {
    const {page, tap, center, touch, log, result} = await setup(t);
    await tap('虚拟鼠标');
    assert.equal(await page.evaluate(() => window.controls.querySelector('.buttons').hidden), true);
    await tap('展开鼠标');
    await page.touchscreen.tap(77, 250);
    assert.deepEqual((await log()).map(c => c.op), ['point','down','up']);
    const [gx, gy] = await center('移动指针');
    await touch('Start', [gx,gy]); await touch('Move', [gx+27,gy+12]); await touch('End');
    const pointer = (await log()).at(-1);
    assert.ok(Math.abs(pointer.x * 390 - 104) < 1 && Math.abs(pointer.y * 790 - 262) < 1);
    const [x, y] = await center('L');
    await touch('Start', [x,y]); await touch('Move', [x+34,y]); await touch('Cancel');
    assert.deepEqual((await log()).map(c => c.op), ['down','point','up']);
    const [wx, wy] = await center('滚轮');
    await touch('Start', [wx,wy]); await touch('Move', [wx,wy+32]); await touch('End');
    assert.deepEqual(await log(), [{op:'wheel',x:0,y:240}]);
    assert.match(await result(), /滚轮/);
    await touch('Start', await center('R'));
    await page.evaluate(() => dispatchEvent(new Event('pagehide')));
    assert.deepEqual(await log(), [{op:'down', button:2},{op:'up'}]);
    assert.equal(await page.evaluate(() => window.controls.host.style.display), 'none');
  });
});

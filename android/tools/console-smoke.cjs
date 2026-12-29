// Optional Playwright smoke test against the exact assets produced by bundleDesktop.
// Only test-owned, intercepted pages are loaded. No live device or account is needed.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const { chromium } = require('playwright');
const assets = path.join(__dirname, '../app/build/generated/glkvm/assets');
const read = name => fs.readFileSync(path.join(assets, name), 'utf8');
const practice = 'https://appassets.androidplatform.net/practice.html';
const login = 'https://sample.local/';
const controls = read('console.js');

function script(url) {
  const local = url === practice;
  let bridge = read('bridge.js').replace('window.webkit.messageHandlers.touchSurface','({postMessage:receive,surface:receive.surface})')
    .replace('false /* allowLocal */','true').replace('false /* allowHID */','true');
  if (local) bridge = bridge.replace("const local = location.protocol === 'file:' && location.pathname.endsWith('/practice.html');", 'const local = true;');
  return '(' + controls + ')(' + JSON.stringify(url) + ',' + local + ',function(receive,WebSocket,KeyboardEvent){\n' + bridge + '\n});';
}

(async () => {
  const browser = await chromium.launch({channel: process.env.CHROME_CHANNEL || undefined, headless: true});
  try {
    const page = await browser.newPage({ viewport: {width: 390, height: 790}, hasTouch: true, isMobile: true });
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    const sockets = [];
    page.on('websocket', socket => sockets.push(socket.url()));
    await page.route('**/*', route => {
      const url = route.request().url();
      if (url === practice) return route.fulfill({
        contentType: 'text/html; charset=utf-8', body: read('practice.html'),
        headers: {'Content-Security-Policy': "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:"}
      });
      if (url === login) return route.fulfill({contentType: 'text/html',
        body: '<canvas width="1280" height="720" style="width:100%"></canvas><input type="password" style="position:fixed;left:20px;top:40px">'});
      return route.abort();
    });
    await page.addInitScript(() => {
      const attach = Element.prototype.attachShadow;
      Element.prototype.attachShadow = function(options) {
        const root = attach.call(this, options);
        if (this.id === 'glkvm-touch-ui') window.testControls = root;
        return root;
      };
    });
    await page.goto(login);
    const back = () => page.evaluate(read('console-back.js'));
    const frame = begin => page.evaluate(read('console-frame.js')+'('+begin+')');
    assert.equal(await frame(true),null);
    assert.equal(await back(), false);
    await page.evaluate(script(practice));
    assert.equal(await page.locator('#glkvm-touch-ui').count(), 0);
    await page.evaluate(script(login));
    assert.equal(await frame(true),null);
    assert.equal(await back(), false);
    assert.equal(await page.locator('#glkvm-touch-ui').isVisible(), false);
    await page.locator('input').tap({timeout:1500});
    await page.locator('input').fill('local-test');
    await page.goto(practice);
    await page.evaluate(script(practice));
    await page.waitForFunction(() => document.getElementById('glkvm-touch-ui')?.style.display === 'block', null, {timeout: 3000});
    const area = await frame(true);
    assert.equal(area.length,4);
    assert.deepEqual(await frame(false),area);
    assert.equal(await page.evaluate(()=>{
      const dock=window.testControls.querySelector('.dock');
      return new DOMMatrix(getComputedStyle(dock).transform).m42===new DOMMatrix(dock.style.transform).m42;
    }),true,'mouse dock should already be at the final tap position');
    const tap = async label => {
      const rect = await page.evaluate(name => {
        const b = [...window.testControls.querySelectorAll('button')].find(el =>
          el.getAttribute('aria-label') === name && el.getBoundingClientRect().width > 0);
        if (!b) throw Error('Button not visible: '+name);
        const r = b.getBoundingClientRect();
        return [r.x + r.width / 2, r.y + r.height / 2];
      }, label);
      await page.touchscreen.tap(...rect);
    };
    await page.touchscreen.tap(120, 200);
    assert.equal(await page.locator('body').getAttribute('data-clicks'), '1');
    await tap('虚拟鼠标');
    await tap('展开鼠标');
    await tap('R');
    assert.equal(await page.locator('body').getAttribute('data-result'), '右键成功');
    await tap('关闭鼠标');
    await page.mouse.move(94,316);
    await page.mouse.down();
    assert.equal(await page.locator('body').getAttribute('data-held'), 'true');
    await page.mouse.move(273,316);
    await page.mouse.up();
    assert.match(await page.locator('body').getAttribute('data-result'), /拖放成功/);
    await page.mouse.click(120,200,{button:'middle'});
    assert.equal(await page.locator('body').getAttribute('data-result'), '中键成功');
    await tap('更多操作'); await tap('外接键盘');
    await page.keyboard.press('Control+c');
    assert.equal(await page.locator('body').getAttribute('data-result'), 'Ctrl + c');
    await tap('停止外接键盘');
    await tap('远程键盘');
    await tap('q');
    assert.match(await page.locator('body').getAttribute('data-result'), /q/i);
    await page.setViewportSize({width: 790, height: 340});
    await tap('a');
    assert.match(await page.locator('body').getAttribute('data-result'), /a/i);
    await tap('符号'); await tap('Shift'); await tap('/');
    assert.equal(await page.locator('body').getAttribute('data-result'), 'Shift + ?');
    assert.equal(await back(), true);
    assert.equal(await back(), false);
    assert.deepEqual(errors, []);
    assert.deepEqual(sockets, []);
    console.log('Passed: origin, login, offline practice, touch, external mouse drag and middle click, portrait and landscape keyboard.');
  } finally {
    await browser.close();
  }
})().catch(error => { console.error(error); process.exitCode = 1; });

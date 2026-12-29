(() => {
  'use strict';
  const local = location.protocol === 'file:' && location.pathname.endsWith('/practice.html');
  const device = false /* allowLocal */;
  const hidAllowed = location.protocol === 'https:' && (false /* allowHID */);
  if (!local && !device && (location.protocol !== 'https:' ||
    !/(^|\.)(glkvm\.cn|gl-inet\.cn|astrowarp\.cn)$/.test(location.hostname))) return;
  const receiver = window.webkit.messageHandlers.touchSurface;
  const id = Array.from(crypto.getRandomValues(new Uint32Array(4))).join('-');
  const arrow = document.createElement('div');
  arrow.setAttribute('aria-hidden', 'true');
  arrow.style.cssText = 'position:fixed;left:0;top:0;width:14px;height:22px;pointer-events:none;z-index:2147483647;transform-origin:top left;display:none';
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 14 22');
  svg.setAttribute('width', '14');
  svg.setAttribute('height', '22');
  const path = document.createElementNS(svg.namespaceURI, 'path');
  path.setAttribute('d', 'M1 1 L13.5 12 L8 12 L11.5 20.2 L8.2 21.5 L5 13 L1.5 17 Z');
  path.setAttribute('fill', '#0b0b0b');
  path.setAttribute('stroke', '#fff');
  path.setAttribute('stroke-width', '1');
  svg.appendChild(path);
  arrow.appendChild(svg);
  let stream, held, enabled = false, cx = null, cy = null, nativeMode = false;
  let nativeViewport = null;
  let hid = null, hidStatus = '';
  const hidRetry = { count: 0, timer: null, exhausted: false, candidateIndex: 0 };
  const heldKeyRoutes = new Map();
  let hidWasHidden = false;
  const HID_MAX_RETRIES = 3;
  const HID_KEEPALIVE_MS = 5000;
  const HID_PONG_TIMEOUT_MS = 4000;
  const known = { el: null, tag: '' };
  const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
  const num = v => { const n = Number(v); return Number.isFinite(n) ? n : 0; };
  const px = v => { const n = parseFloat(v); return Number.isFinite(n) ? n : 0; };
  let topWindow = window;
  let isFramed = false;
  try {
    topWindow = window.top || window;
    isFramed = topWindow !== window;
    if (isFramed) {
      if (!topWindow || !topWindow.document || window.parent !== topWindow) return;
      const frame = window.frameElement;
      if (!frame) return;
      if (frame.ownerDocument && frame.ownerDocument !== topWindow.document) return;
    }
  } catch (e) { return; }
  let frameProjection = null;
  function readFrameProjection() {
    if (!isFramed) return null;
    try {
      if (!topWindow || !topWindow.document || window.parent !== topWindow) return null;
      const frame = window.frameElement;
      if (!frame || (frame.ownerDocument && frame.ownerDocument !== topWindow.document)) return null;
      if (!isVisible(frame)) return null;
      const r = frame.getBoundingClientRect();
      if (!(r.width > 0) || !(r.height > 0)) return null;
      const st = styleOf(frame);
      const bl = px(st.borderLeftWidth), bt = px(st.borderTopWidth);
      const br = px(st.borderRightWidth), bb = px(st.borderBottomWidth);
      const pl = px(st.paddingLeft), pt = px(st.paddingTop);
      const pr = px(st.paddingRight), pb = px(st.paddingBottom);
      let cw, ch;
      if (typeof frame.clientWidth === 'number' && frame.clientWidth > 0 &&
          typeof frame.clientHeight === 'number' && frame.clientHeight > 0) {
        cw = frame.clientWidth - pl - pr;
        ch = frame.clientHeight - pt - pb;
      } else {
        cw = num(r.width) - bl - br - pl - pr;
        ch = num(r.height) - bt - bb - pt - pb;
      }
      if (!(cw > 0) || !(ch > 0)) return null;
      const innerW = Math.max(1, num(window.innerWidth)), innerH = Math.max(1, num(window.innerHeight));
      return {left: num(r.left) + bl + pl, top: num(r.top) + bt + pt,
              width: cw, height: ch, sx: cw / innerW, sy: ch / innerH, window: topWindow};
    } catch (e) { return null; }
  }
  function refreshFrameProjection() {
    if (!isFramed) { frameProjection = null; return true; }
    frameProjection = readFrameProjection();
    return !!frameProjection;
  }
  function viewportFor(win) {
    let root = null;
    try {
      const docEl = win && win.document && win.document.documentElement;
      if (docEl && typeof docEl.getBoundingClientRect === 'function') root = docEl.getBoundingClientRect();
    } catch (e) { root = null; }
    if (nativeViewport && win === topWindow) {
      const rootLeft = root ? num(root.left) : -num(win?.scrollX ?? win?.pageXOffset);
      const rootTop = root ? num(root.top) : -num(win?.scrollY ?? win?.pageYOffset);
      const left = nativeViewport.x + rootLeft;
      const top = nativeViewport.y + rootTop;
      const width = nativeViewport.width, height = nativeViewport.height;
      return {left, top, width, height, right: left + width, bottom: top + height, visualX: false, visualY: false, native: true};
    }
    const vp = win && win.visualViewport;
    const ox = num(vp?.offsetLeft), oy = num(vp?.offsetTop);
    const width = num(vp?.width) || num(win?.innerWidth), height = num(vp?.height) || num(win?.innerHeight);
    const scrollX = num(win?.scrollX ?? win?.pageXOffset);
    const scrollY = num(win?.scrollY ?? win?.pageYOffset);
    const tolerance = 2;
    const visualX = !!root && ox !== 0 && Math.abs((num(root.left) + scrollX) + ox) <= tolerance;
    const visualY = !!root && oy !== 0 && Math.abs((num(root.top) + scrollY) + oy) <= tolerance;
    const left = visualX ? 0 : ox, top = visualY ? 0 : oy;
    return {left, top, width, height, right: left + width, bottom: top + height, visualX, visualY, native: false};
  }
  function viewportRect() { return viewportFor(window); }
  function topViewportRect() { return frameProjection ? viewportFor(frameProjection.window) : viewportRect(); }
  function frameTopClippedRect() {
    if (!frameProjection) return null;
    const tv = viewportFor(frameProjection.window);
    const left = Math.max(frameProjection.left, tv.left);
    const top = Math.max(frameProjection.top, tv.top);
    const right = Math.min(frameProjection.left + frameProjection.width, tv.right);
    const bottom = Math.min(frameProjection.top + frameProjection.height, tv.bottom);
    if (!(right > left) || !(bottom > top)) return null;
    return {left, top, right, bottom, width: right - left, height: bottom - top};
  }
  function toTopPoint(x, y) {
    return frameProjection ? {x: frameProjection.left + x * frameProjection.sx,
                              y: frameProjection.top + y * frameProjection.sy} : {x, y};
  }
  function toChildPoint(x, y) {
    return frameProjection ? {x: (x - frameProjection.left) / frameProjection.sx,
                              y: (y - frameProjection.top) / frameProjection.sy} : {x, y};
  }
  const CLIPPING = ['hidden','clip','scroll','auto'];
  function styleOf(el) {
    try {
      const win = el && el.ownerDocument && el.ownerDocument.defaultView;
      if (win && typeof win.getComputedStyle === 'function') return win.getComputedStyle(el) || {};
    } catch (e) {}
    return getComputedStyle(el) || {};
  }
  function sourceSize(el) {
    const tag = el.tagName;
    const w = tag === 'VIDEO' ? el.videoWidth : tag === 'IMG' ? el.naturalWidth : tag === 'CANVAS' ? el.width : 0;
    const h = tag === 'VIDEO' ? el.videoHeight : tag === 'IMG' ? el.naturalHeight : tag === 'CANVAS' ? el.height : 0;
    return {w: Math.max(0, num(w)), h: Math.max(0, num(h))};
  }
  function isVisible(el) {
    if (el.hidden || el.isConnected === false) return false;
    for (let node = el; node; node = node.parentElement) {
      const st = styleOf(node);
      if (st.display === 'none' || st.visibility === 'hidden' || st.visibility === 'collapse') return false;
      if (parseFloat(st.opacity) <= 0) return false;
    }
    return true;
  }
  function rect(el) {
    const r = el.getBoundingClientRect(), style = styleOf(el);
    const left = r.left + px(style.borderLeftWidth) + px(style.paddingLeft);
    const top = r.top + px(style.borderTopWidth) + px(style.paddingTop);
    const w = Math.max(0, r.width - px(style.borderLeftWidth) - px(style.borderRightWidth)
      - px(style.paddingLeft) - px(style.paddingRight));
    const h = Math.max(0, r.height - px(style.borderTopWidth) - px(style.borderBottomWidth)
      - px(style.paddingTop) - px(style.paddingBottom));
    const src = sourceSize(el);
    const ratio = src.w > 0 && src.h > 0 ? src.w / src.h : 0;
    if (ratio > 0 && style.objectFit !== 'cover' && w > 0 && h > 0) {
      let cw = w, ch = h;
      if (w / h > ratio) cw = h * ratio; else ch = w / ratio;
      return {left: left + (w - cw) / 2, top: top + (h - ch) / 2, w: cw, h: ch};
    }
    return {left, top, w, h};
  }
  function clippedRect(el, r) {
    let left = r.left, top = r.top, right = r.left + r.w, bottom = r.top + r.h;
    for (let node = el.parentElement; node; node = node.parentElement) {
      if (node === document.body || node === document.documentElement) continue;
      const st = styleOf(node);
      const clipX = CLIPPING.includes(st.overflowX || st.overflow);
      const clipY = CLIPPING.includes(st.overflowY || st.overflow);
      if ((!clipX && !clipY) || typeof node.getBoundingClientRect !== 'function') continue;
      const ar = node.getBoundingClientRect();
      if (clipX) { left = Math.max(left, ar.left); right = Math.min(right, ar.left + ar.width); }
      if (clipY) { top = Math.max(top, ar.top); bottom = Math.min(bottom, ar.top + ar.height); }
    }
    return {left, top, w: Math.max(0, right - left), h: Math.max(0, bottom - top)};
  }
  function visibleRect(el) {
    const r = clippedRect(el, rect(el)), vp = viewportRect();
    let left = Math.max(r.left, vp.left), top = Math.max(r.top, vp.top);
    let right = Math.min(r.left + r.w, vp.right), bottom = Math.min(r.top + r.h, vp.bottom);
    if (frameProjection) {
      const clipped = frameTopClippedRect();
      if (!clipped) return {left, top, w: 0, h: 0};
      const a = toChildPoint(clipped.left, clipped.top), b = toChildPoint(clipped.right, clipped.bottom);
      left = Math.max(left, Math.min(a.x, b.x));
      top = Math.max(top, Math.min(a.y, b.y));
      right = Math.min(right, Math.max(a.x, b.x));
      bottom = Math.min(bottom, Math.max(a.y, b.y));
    }
    return {left, top, w: Math.max(0, right - left), h: Math.max(0, bottom - top)};
  }
  function streamRect() {
    if (!stream || !stream.isConnected) return null;
    if (isFramed && !frameTopClippedRect()) return null;
    const vr = visibleRect(stream);
    return vr.w >= 1 && vr.h >= 1 ? vr : null;
  }
  function hinted(el) {
    if (el.id === 'stream-image') return true;
    if (typeof el.closest === 'function' && el.closest('#stream-box,#stream-window,[class*="stream"],[class*="video"],[class*="kvm"]')) return true;
    const alt = el.getAttribute ? (el.getAttribute('alt') || '') : '';
    const text = [el.id, typeof el.className === 'string' ? el.className : '', alt].join(' ');
    return /(stream|video|kvm|remote|desktop|screen|console)/i.test(text);
  }
  function displayZoom() {
    if (nativeViewport && Number.isFinite(nativeViewport.scale) && nativeViewport.scale > 0) {
      return nativeViewport.scale;
    }
    const z = Number(window.visualViewport?.scale);
    return Number.isFinite(z) && z > 0 ? z : 1;
  }
  function plausible(el, src, r, vr) {
    const tag = el.tagName;
    if (tag === 'VIDEO') {
      if (src.w < 320 || src.h < 180) return false;
    } else if (tag === 'CANVAS') {
      const large = src.w >= 640 && src.h >= 360;
      if (!large && !(local && hinted(el))) return false;
    } else if (tag === 'IMG') {
      if (!hinted(el) || src.w < 320 || src.h < 180) return false;
    } else return false;
    const ratio = src.w / Math.max(1, src.h);
    if (!(ratio >= 0.4 && ratio <= 4)) return false;
    const z = displayZoom();
    if (r.w * z < 140 || r.h * z < 75 || vr.w * z < 32 || vr.h * z < 18) return false;
    return true;
  }
  function plausibleKnown(el, src, r, vr) {
    if (!el || el.isConnected === false || (el.ownerDocument && el.ownerDocument !== document)) return false;
    if (!known.tag || el.tagName !== known.tag) return false;
    if (el.tagName !== 'VIDEO' && el.tagName !== 'CANVAS' && el.tagName !== 'IMG') return false;
    if (!isVisible(el)) return false;
    if (!(src.w > 0 && src.h > 0)) return false;
    const ratio = src.w / Math.max(1, src.h);
    if (!(ratio >= 0.4 && ratio <= 4)) return false;
    return r.w >= 1 && r.h >= 1 && vr.w >= 1 && vr.h >= 1;
  }
  function visibleTop(el, vr) {
    if (typeof document.elementsFromPoint !== 'function') return 1;
    let hits = 0, total = 0;
    for (let ix = 0; ix < 5; ix++) for (let iy = 0; iy < 4; iy++) {
      const x = vr.left + vr.w * (ix + 0.5) / 5;
      const y = vr.top + vr.h * (iy + 0.5) / 4;
      let stack;
      try { stack = document.elementsFromPoint(x, y) || []; } catch (e) { return 1; }
      total++;
      if (!stack.length) { hits++; continue; }
      let blocked = false;
      for (const node of stack) {
        if (node === el || (node.contains && node.contains(el)) || (el.contains && el.contains(node))) break;
        if (node.tagName === 'VIDEO' || node.tagName === 'CANVAS' || node.tagName === 'IMG') { blocked = true; break; }
      }
      if (!blocked) hits++;
    }
    return total ? hits / total : 1;
  }
  function locate() {
    if (document.hidden) return null;
    const candidates = document.querySelectorAll('video,canvas,img');
    if (known.el && (known.el.isConnected === false ||
        (known.el.ownerDocument && known.el.ownerDocument !== document) ||
        Array.from(candidates).indexOf(known.el) < 0)) {
      known.el = null;
      known.tag = '';
    }
    if (known.el) {
      const el = known.el;
      const src = sourceSize(el), r = rect(el), vr = visibleRect(el);
      if (plausibleKnown(el, src, r, vr)) {
        const top = visibleTop(el, vr);
        if (top > 0) return el;
      }
    }
    let best = null, bestScore = 0;
    for (const el of candidates) {
      if (!el || el.isConnected === false || !isVisible(el)) continue;
      if (el.tagName !== 'VIDEO' && el.tagName !== 'CANVAS' && el.tagName !== 'IMG') continue;
      const src = sourceSize(el);
      if ((el.tagName === 'VIDEO' || el.tagName === 'CANVAS' || el.tagName === 'IMG') && (src.w <= 0 || src.h <= 0)) continue;
      const r = rect(el), vr = visibleRect(el);
      if (!plausible(el, src, r, vr)) continue;
      const top = visibleTop(el, vr);
      if (!(top > 0)) continue;
      const score = vr.w * vr.h * (0.2 + 0.8 * top) * (1 + 0.35 * Math.min(1, (src.w * src.h) / (1920 * 1080)));
      if (score > bestScore) { best = el; bestScore = score; }
    }
    return best;
  }
  function clientPoint(vr) {
    if (cx === null || cy === null) {
      cx = vr.left + 0.4 * vr.w;
      cy = vr.top + 0.4 * vr.h;
    }
    return {
      clientX: clamp(cx, vr.left, vr.left + Math.max(0, vr.w - 1)),
      clientY: clamp(cy, vr.top, vr.top + Math.max(0, vr.h - 1))
    };
  }
  function point(el) {
    const vr = visibleRect(el);
    if (vr.w < 1 || vr.h < 1) return null;
    return clientPoint(vr);
  }
  function setFromViewport(vr, c) {
    const vp = topViewportRect();
    let topX = vp.left + clamp(num(c.x), 0, 1) * vp.width;
    let topY = vp.top + clamp(num(c.y), 0, 1) * vp.height;
    if (frameProjection) {
      const clipped = frameTopClippedRect();
      if (!clipped) return false;
      topX = clamp(topX, clipped.left, clipped.right);
      topY = clamp(topY, clipped.top, clipped.bottom);
    }
    const local = toChildPoint(topX, topY);
    cx = clamp(local.x, vr.left, vr.left + Math.max(0, vr.w - 1));
    cy = clamp(local.y, vr.top, vr.top + Math.max(0, vr.h - 1));
    return true;
  }
  function draw() {
    const vr = streamRect();
    if (nativeMode || !enabled || !vr) { arrow.style.display = 'none'; return; }
    if (!arrow.isConnected) document.documentElement.appendChild(arrow);
    const p = clientPoint(vr), full = rect(stream), src = sourceSize(stream);
    if (!(full.w > 0) || !(src.w > 0)) { arrow.style.display = 'none'; return; }
    const s = full.w / src.w;
    if (!(s > 0) || !Number.isFinite(s)) { arrow.style.display = 'none'; return; }
    const tip = 1, right = 13, bottom = 21;
    const flipX = p.clientX + right * s > vr.left + vr.w && p.clientX - right * s >= vr.left;
    const flipY = p.clientY + bottom * s > vr.top + vr.h && p.clientY - bottom * s >= vr.top;
    const sx = flipX ? -s : s, sy = flipY ? -s : s;
    const tx = p.clientX - sx * tip, ty = p.clientY - sy * tip;
    const lx0 = tip + (vr.left - p.clientX) / sx, lx1 = tip + (vr.left + vr.w - p.clientX) / sx;
    const ly0 = tip + (vr.top - p.clientY) / sy, ly1 = tip + (vr.top + vr.h - p.clientY) / sy;
    const x0 = Math.max(0, Math.min(lx0, lx1)), x1 = Math.min(14, Math.max(lx0, lx1));
    const y0 = Math.max(0, Math.min(ly0, ly1)), y1 = Math.min(22, Math.max(ly0, ly1));
    if (x1 <= x0 || y1 <= y0) { arrow.style.display = 'none'; return; }
    arrow.style.display = 'block';
    arrow.style.transform = 'translate(' + tx + 'px,' + ty + 'px) scale(' + sx + ',' + sy + ')';
    arrow.style.clipPath = 'inset(' + y0 + 'px ' + (14 - x1) + 'px ' + (22 - y1) + 'px ' + x0 + 'px)';
  }
  const physical = new Set();
  function emitAt(el, type, button, buttons, deltaY, clientX, clientY, deltaX = 0) {
    const args = {bubbles:true, cancelable:true, composed:true, view:window, clientX, clientY, button, buttons, deltaX, deltaY};
    if (type === 'wheel') {
      const ctrl = physical.has('ControlLeft') || physical.has('ControlRight');
      el.dispatchEvent(new WheelEvent(type,{...args, ctrlKey:ctrl}));
    }
    else {
      if (window.PointerEvent) el.dispatchEvent(new PointerEvent(type.replace('mouse','pointer'), {
        ...args, pointerType:'mouse', pointerId:1, isPrimary:true, button:type === 'mousemove' ? -1 : button
      }));
      el.dispatchEvent(new MouseEvent(type,args));
    }
  }
  function emit(el, type, button, buttons, deltaY = 0, deltaX = 0) {
    const p = point(el);
    if (!p) return;
    emitAt(el, type, button, buttons, deltaY, p.clientX, p.clientY, deltaX);
  }
  function postHidStatus(status) {
    if (hidStatus === status) return;
    hidStatus = status;
    receiver.postMessage({id, hidStatus: status});
  }
  function clearHidTimers(state) {
    if (!state) return;
    for (const key of ['timeout', 'pongTimeout', 'nextPing']) {
      if (state[key] && typeof clearTimeout === 'function') clearTimeout(state[key]);
      state[key] = null;
    }
  }
  function clearHidRetry() {
    if (hidRetry.timer && typeof clearTimeout === 'function') clearTimeout(hidRetry.timer);
    hidRetry.timer = null;
  }
  function resetHidRetry() {
    clearHidRetry();
    hidRetry.count = 0;
    hidRetry.exhausted = false;
    hidRetry.candidateIndex = 0;
  }
  function hidSocketCandidates() {
    if (location.protocol !== 'https:' || typeof location.host !== 'string' ||
        !location.host || /\s|[\\/@]/.test(location.host)) return [];
    const origin = 'https://' + location.host;
    if (location.origin !== origin) return [];
    const pathname = typeof location.pathname === 'string' && location.pathname.startsWith('/')
      ? location.pathname : '/';
    const slash = pathname.lastIndexOf('/');
    const directory = slash >= 0 ? pathname.slice(0, slash + 1) : '/';
    const urls = [];
    function add(prefix) {
      const url = 'wss://' + location.host + prefix + 'api/ws?stream=false';
      if (!urls.includes(url)) urls.push(url);
    }
    add(directory);
    add('/');
    return urls;
  }
  function scheduleHidCandidateFallback() {
    clearHidRetry();
    if (typeof setTimeout !== 'function') return;
    hidRetry.timer = setTimeout(() => {
      hidRetry.timer = null;
      if (!hidAllowed || local || hid || document.hidden || !stream || !stream.isConnected || !streamRect()) return;
      ensureHidSocket();
    }, 0);
  }
  function closeHid(status) {
    const state = hid;
    if (!state) return;
    if (held && held.route === 'hid') buttonUp();
    releaseHeldKeys('hid');
    hid = null;
    clearHidTimers(state);
    try {
      state.socket.onopen = state.socket.onmessage = state.socket.onclose = state.socket.onerror = null;
      state.socket.close();
    } catch (e) {}
    resetHidRetry();
    if (status) postHidStatus(status);
  }
  function hidReady() { return !!hid && hid.state === 'ready'; }
  function hidSend(payload) {
    if (!hidReady()) return false;
    try {
      hid.socket.send(JSON.stringify(payload));
      return true;
    } catch (e) {
      failHid(hid, 'error');
      return false;
    }
  }
  function scheduleHidPing(state) {
    if (typeof setTimeout !== 'function') return;
    if (state.nextPing && typeof clearTimeout === 'function') clearTimeout(state.nextPing);
    state.nextPing = setTimeout(() => {
      if (hid !== state || state.state !== 'ready') return;
      state.nextPing = null;
      try {
        state.socket.send(JSON.stringify({event_type:'ping', event:{}}));
      } catch (e) {
        failHid(state, 'error');
        return;
      }
      if (typeof setTimeout === 'function') {
        state.pongTimeout = setTimeout(() => {
          if (hid === state && state.state === 'ready') failHid(state, 'timeout');
        }, HID_PONG_TIMEOUT_MS);
      }
      scheduleHidPing(state);
    }, HID_KEEPALIVE_MS);
  }
  function scheduleHidRetry() {
    if (hidRetry.timer || hidRetry.exhausted) return;
    if (hidRetry.count >= HID_MAX_RETRIES) {
      hidRetry.exhausted = true;
      return;
    }
    if (typeof setTimeout !== 'function') return;
    hidRetry.count += 1;
    const delay = 1200 * hidRetry.count;
    hidRetry.timer = setTimeout(() => {
      hidRetry.timer = null;
      if (!hidAllowed || local || hid || document.hidden || !stream || !stream.isConnected || !streamRect()) return;
      ensureHidSocket();
    }, delay);
  }
  function failHid(state, status) {
    if (!state || hid !== state) return;
    clearHidTimers(state);
    hid = null;
    try {
      state.socket.onopen = state.socket.onmessage = state.socket.onclose = state.socket.onerror = null;
      state.socket.close();
    } catch (e) {}
    if (held && held.route === 'hid') {
      const h = held; held = null;
      emitAt(h.el,'mouseup',h.b,0,0,h.clientX,h.clientY);
    }
    for (const [code, route] of Array.from(heldKeyRoutes.entries()).reverse()) {
      if (route !== 'hid') continue;
      heldKeyRoutes.delete(code);
      sendKey('keyup', code, physical);
    }
    postHidStatus(status);
    if (hidAllowed && !local && !document.hidden && stream && stream.isConnected && streamRect()) {
      const candidates = hidSocketCandidates();
      if (state.state === 'ready') {
        hidRetry.candidateIndex = state.candidateIndex;
        scheduleHidRetry();
      } else if (state.candidateIndex + 1 < candidates.length) {
        hidRetry.candidateIndex = state.candidateIndex + 1;
        scheduleHidCandidateFallback();
      } else {
        hidRetry.candidateIndex = 0;
        scheduleHidRetry();
      }
    }
    draw();
  }
  function ensureHidSocket() {
    if (!hidAllowed || local || document.hidden || !stream || !stream.isConnected || !streamRect() ||
        hidRetry.exhausted) {
      if (hid) closeHid('closed');
      return;
    }
    if (hid || hidRetry.timer) return;
    if (typeof WebSocket === 'undefined') {
      hidRetry.exhausted = true;
      postHidStatus('unavailable');
      return;
    }
    const candidates = hidSocketCandidates();
    if (!candidates.length) {
      hidRetry.exhausted = true;
      postHidStatus('unavailable');
      return;
    }
    const candidateIndex = hidRetry.candidateIndex % candidates.length;
    let socket;
    try {
      socket = new WebSocket(candidates[candidateIndex]);
    } catch (e) {
      if (candidateIndex + 1 < candidates.length) {
        hidRetry.candidateIndex = candidateIndex + 1;
        scheduleHidCandidateFallback();
      } else {
        hidRetry.exhausted = true;
        postHidStatus('unavailable');
      }
      return;
    }
    const state = { socket, state: 'connecting', timeout: null, pongTimeout: null, nextPing: null,
                    candidateIndex };
    hid = state;
    postHidStatus('connecting');
    socket.onopen = () => {
      if (hid !== state) return;
      try {
        socket.send(JSON.stringify({event_type:'ping', event:{}}));
      } catch (e) {
        failHid(state, 'error');
        return;
      }
      if (typeof setTimeout === 'function') {
        state.timeout = setTimeout(() => {
          if (hid === state && state.state === 'connecting') failHid(state, 'timeout');
        }, 2500);
      }
    };
    socket.onmessage = (event) => {
      if (hid !== state) return;
      let message = null;
      try {
        message = typeof event.data === 'string' ? JSON.parse(event.data) : null;
      } catch (e) { message = null; }
      if (message && (message.event_type === 'pong' || message.event_type === 'loop')) {
        if (state.state === 'connecting') {
          if (state.timeout && typeof clearTimeout === 'function') clearTimeout(state.timeout);
          state.timeout = null;
          state.state = 'ready';
          hidRetry.count = 0;
          hidRetry.exhausted = false;
          hidRetry.candidateIndex = state.candidateIndex;
          postHidStatus('connected');
          scheduleHidPing(state);
        } else if (state.state === 'ready') {
          if (state.pongTimeout && typeof clearTimeout === 'function') clearTimeout(state.pongTimeout);
          state.pongTimeout = null;
        }
      }
    };
    socket.onclose = () => failHid(state, 'closed');
    socket.onerror = () => failHid(state, 'error');
  }
  function hidMovePayload(clientX, clientY) {
    if (!stream) return null;
    const full = rect(stream);
    if (!(full.w > 0) || !(full.h > 0)) return null;
    const fx = clamp((num(clientX) - full.left) / full.w, 0, 1);
    const fy = clamp((num(clientY) - full.top) / full.h, 0, 1);
    const x = clamp(Math.round(fx * 65535) - 32768, -32768, 32767);
    const y = clamp(Math.round(fy * 65535) - 32768, -32768, 32767);
    return {event_type:'mouse_move', event:{to:{x, y}}};
  }
  function sendHidMove(clientX, clientY) {
    const payload = hidMovePayload(clientX, clientY);
    if (!payload) return false;
    return hidSend(payload);
  }
  function hidButtonName(button) {
    return button === 0 ? 'left' : button === 1 ? 'middle' : button === 2 ? 'right' : null;
  }
  function sendHidButton(button, state) {
    const name = hidButtonName(button);
    if (!name) return false;
    return hidSend({event_type:'mouse_button', event:{button:name, state:!!state}});
  }
  function hidWheelStep(value) {
    const n = num(value);
    if (!Number.isFinite(n) || n === 0) return 0;
    const scaled = Math.sign(n) * Math.round(Math.abs(n) / 120);
    return clamp(scaled, -128, 127);
  }
  function sendHidWheel(stepX, stepY) {
    const x = clamp(Math.round(num(stepX)), -128, 127);
    const y = clamp(Math.round(num(stepY)), -128, 127);
    if (!x && !y) return false;
    return hidSend({event_type:'mouse_wheel', event:{delta:[{x, y}], squash:true}});
  }
  function sendHidKey(code, state) {
    if (typeof code !== 'string' || !code.length || code.length > 40) return false;
    return hidSend({event_type:'key', event:{key:code, state:!!state, finish:false}});
  }
  function keyDown(code) {
    if (!code || heldKeyRoutes.has(code)) return;
    const route = hidReady() ? 'hid' : 'dom';
    heldKeyRoutes.set(code, route);
    if (route === 'hid') {
      sendHidKey(code, true);
    } else {
      physical.add(code);
      sendKey('keydown', code, physical);
    }
  }
  function keyUp(code) {
    if (!code) return;
    const route = heldKeyRoutes.get(code);
    if (!route) return;
    heldKeyRoutes.delete(code);
    if (route === 'hid') sendHidKey(code, false);
    else sendKey('keyup', code, physical);
  }
  function releaseHeldKeys(routeFilter) {
    for (const code of Array.from(heldKeyRoutes.keys()).reverse()) {
      const route = heldKeyRoutes.get(code);
      if (routeFilter && route !== routeFilter) continue;
      heldKeyRoutes.delete(code);
      if (route === 'hid') {
        if (!sendHidKey(code, false)) sendKey('keyup', code, physical);
      } else {
        sendKey('keyup', code, physical);
      }
    }
  }
  function buttonUp() {
    if (held) {
      const h = held; held = null;
      if (h.route === 'hid') {
        if (!sendHidButton(h.b, false)) {
          emitAt(h.el,'mouseup',h.b,0,0,h.clientX,h.clientY);
        }
      } else {
        emitAt(h.el,'mouseup',h.b,0,0,h.clientX,h.clientY);
      }
    }
  }
  function release() {
    buttonUp();
    releaseHeldKeys();
    for (const code of [...physical].reverse()) sendKey('keyup',code,physical);
  }
  function hidCode(n) {
    if (n>=4 && n<=29) return 'Key'+String.fromCharCode(n+61);
    if (n>=30 && n<=39) return 'Digit'+((n-29)%10);
    if (n>=58 && n<=69) return 'F'+(n-57);
    if (n>=89 && n<=97) return 'Numpad'+(n-88);
    if (n>=224) return ['ControlLeft','ShiftLeft','AltLeft','MetaLeft','ControlRight','ShiftRight','AltRight','MetaRight'][n-224];
    if (n>=98) return ['Numpad0','NumpadDecimal','IntlBackslash','ContextMenu'][n-98];
    if (n>=70) return ['PrintScreen','ScrollLock','Pause','Insert','Home','PageUp','Delete','End','PageDown',
      'ArrowRight','ArrowLeft','ArrowDown','ArrowUp','NumLock','NumpadDivide','NumpadMultiply','NumpadSubtract',
      'NumpadAdd','NumpadEnter'][n-70];
    return ['Enter','Escape','Backspace','Tab','Space','Minus','Equal','BracketLeft','BracketRight','Backslash',
      'IntlHash','Semicolon','Quote','Backquote','Comma','Period','Slash','CapsLock'][n-40];
  }
  function sendKey(type,code,pressed) {
    if (type === 'keydown') pressed.add(code); else pressed.delete(code);
    if (!stream) return;
    const target = stream.closest('#stream-window') || stream;
    const mod = k => pressed.has(k+'Left') || pressed.has(k+'Right');
    const raw = code === 'Space' ? ' ' : code.replace(/^Key|^Digit/,'').replace(/^(Control|Shift|Alt|Meta)(Left|Right)$/,'$1');
    const key = raw.length === 1 && !mod('Shift') ? raw.toLowerCase() : raw;
    target.dispatchEvent(new KeyboardEvent(type,{code,key,bubbles:true,cancelable:true,
      ctrlKey:mod('Control'),shiftKey:mod('Shift'),metaKey:mod('Meta'),altKey:mod('Alt')}));
  }
  function shortcut(codes) {
    if (!Array.isArray(codes) || !codes.length || codes.length > 6) return;
    const clean = codes.filter(code => typeof code === 'string' && code.length > 0 && code.length <= 40);
    if (!clean.length) return;
    if (hidReady()) {
      for (const code of clean) sendHidKey(code, true);
      for (const code of [...clean].reverse()) sendHidKey(code, false);
      return;
    }
    const pressed = new Set();
    for (const code of clean) sendKey('keydown',code,pressed);
    for (const code of [...clean].reverse()) sendKey('keyup',code,pressed);
  }
  let lastGeometry = '';
  function geometryOf(el) {
    const localVp = viewportRect();
    if (!(localVp.width >= 1) || !(localVp.height >= 1)) return null;
    const vr = visibleRect(el);
    if (vr.w < 1 || vr.h < 1) return null;
    const tv = topViewportRect();
    if (!(tv.width >= 1) || !(tv.height >= 1)) return null;
    const a = toTopPoint(vr.left, vr.top), b = toTopPoint(vr.left + vr.w, vr.top + vr.h);
    const rawLeft = Math.min(a.x, b.x), rawTop = Math.min(a.y, b.y);
    const rawRight = Math.max(a.x, b.x), rawBottom = Math.max(a.y, b.y);
    const left = Math.max(rawLeft, tv.left), top = Math.max(rawTop, tv.top);
    const right = Math.min(rawRight, tv.right), bottom = Math.min(rawBottom, tv.bottom);
    if (!(right - left >= 0.01) || !(bottom - top >= 0.01)) return null;
    const x = clamp((left - tv.left) / tv.width, 0, 1);
    const y = clamp((top - tv.top) / tv.height, 0, 1);
    const width = clamp((right - left) / tv.width, 0, 1 - x);
    const height = clamp((bottom - top) / tv.height, 0, 1 - y);
    const fullRect = rect(el), src = sourceSize(el);
    const fa = toTopPoint(fullRect.left, fullRect.top);
    const fb = toTopPoint(fullRect.left + fullRect.w, fullRect.top + fullRect.h);
    const full = {width: Math.abs(fb.x - fa.x) / tv.width, height: Math.abs(fb.y - fa.y) / tv.height};
    const source = {width: src.w, height: src.h};
    if (!(width > 0 && height > 0) || !(full.width > 0 && full.height > 0)) return null;
    return {bounds: {x, y, width, height}, full, source};
  }
  function geometryKey(g) {
    const vp = window.visualViewport;
    const tv = topViewportRect();
    const frame = frameProjection;
    return [g.bounds.x, g.bounds.y, g.bounds.width, g.bounds.height,
            g.full.width, g.full.height, g.source.width, g.source.height,
            vp?.offsetLeft, vp?.offsetTop, vp?.width, vp?.height, vp?.scale || 1,
            tv.left, tv.top, tv.width, tv.height,
            frame ? frame.left : 0, frame ? frame.top : 0,
            frame ? frame.width : 0, frame ? frame.height : 0,
            frame ? frame.sx : 1, frame ? frame.sy : 1]
      .map(v => num(v).toFixed(4)).join(',');
  }
  function postGeometry(g) {
    // Only the in-page Android adapter can operate on a live DOM element.
    receiver.surface?.(stream, reportGeometry);
    receiver.postMessage({id, ready:true, bounds:g.bounds, full:g.full, source:g.source});
  }
  function reportGeometry() {
    if (!stream) return;
    const g = geometryOf(stream);
    if (!g) return;
    const key = geometryKey(g);
    if (key === lastGeometry) return;
    lastGeometry = key;
    postGeometry(g);
  }
  let hiddenFooters = [];
  let footerCheckAt = -Infinity;
  const FOOTER_CHECK_MS = 800;
  function footerDocument() {
    return frameProjection && frameProjection.window && frameProjection.window.document
      ? frameProjection.window.document : document;
  }
  function restoreFooters() {
    for (const hidden of hiddenFooters) {
      try {
        const style = hidden.el.style;
        if (hidden.display) style.setProperty('display', hidden.display, hidden.priority);
        else style.removeProperty('display');
      } catch (e) {}
    }
    hiddenFooters = [];
    footerCheckAt = -Infinity;
  }
  const INTERACTIVE = 'form,dialog,[role="dialog"],[role="alertdialog"],button,a,select,textarea,input';
  function findFooter(doc) {
    if (!doc || typeof doc.querySelectorAll !== 'function') return null;
    let nodes;
    try { nodes = doc.querySelectorAll('footer,div,section,p,span,aside'); } catch (e) { return null; }
    const vp = topViewportRect();
    let best = null, bestArea = 0;
    for (const el of nodes) {
      try {
        if (!el || el.isConnected === false) continue;
        const tag = el.tagName;
        if (!tag || ['SCRIPT','STYLE','VIDEO','CANVAS','IMG','BODY','HTML'].includes(tag)) continue;
        if (stream && ((el === stream) || (el.contains && el.contains(stream)))) continue;
        if (typeof el.closest === 'function' && el.closest(INTERACTIVE)) continue;
        if (typeof el.querySelector === 'function' &&
            el.querySelector('video,canvas,img,' + INTERACTIVE)) continue;
        const r = el.getBoundingClientRect();
        if (r.width < 40 || r.width > vp.width * 1.05) continue;
        if (r.width < r.height * 2 || r.height < 8 || r.height > 44) continue;
        const top = num(r.top), bottom = top + num(r.height);
        if (bottom < vp.top + vp.height * 0.75 || top > vp.bottom) continue;
        const text = ((el.innerText || el.textContent || '')).replace(/\s+/g, ' ').trim();
        if (text.length > 160) continue;
        if (!/Direct\s+H\.?264/i.test(text) || !/fps\b/i.test(text)) continue;
        if (!isVisible(el)) continue;
        const area = r.width * r.height;
        if (area > bestArea) { best = el; bestArea = area; }
      } catch (e) {}
    }
    return best;
  }
  function syncFooter() {
    const doc = footerDocument();
    if (!stream || !stream.isConnected || !doc || doc.hidden) {
      const had = hiddenFooters.length > 0;
      restoreFooters();
      return had;
    }
    if (hiddenFooters.length) {
      if (hiddenFooters.every(h => h.el.isConnected && h.doc === doc)) return false;
      restoreFooters();
    }
    const now = Date.now();
    if (now - footerCheckAt < FOOTER_CHECK_MS) return false;
    footerCheckAt = now;
    const target = findFooter(doc);
    if (!target) return false;
    const style = target.style;
    hiddenFooters.push({el: target, doc, display: style.getPropertyValue('display'),
                        priority: style.getPropertyPriority('display')});
    style.setProperty('display', 'none', 'important');
    return true;
  }
  function loseStream() {
    release();
    closeHid('closed');
    resetHidRetry();
    if (stream) { stream = null; lastGeometry = ''; receiver.postMessage({id, ready:false}); }
    restoreFooters();
    draw();
  }
  function scan() {
    if (isFramed && !refreshFrameProjection()) {
      if (stream) loseStream();
      return;
    }
    const next = locate();
    if (next !== stream) {
      release();
      closeHid('closed');
      resetHidRetry();
      stream = next;
      if (stream) {
        known.el = stream;
        known.tag = stream.tagName;
      }
      lastGeometry = '';
      const g = stream ? geometryOf(stream) : null;
      if (g) {
        lastGeometry = geometryKey(g);
        postGeometry(g);
      } else {
        stream = null;
        receiver.postMessage({id, ready:false});
      }
    } else if (stream) {
      if (!geometryOf(stream)) { loseStream(); return; }
      reportGeometry();
    }
    const footerChanged = syncFooter();
    if (footerChanged && stream) {
      if (!geometryOf(stream)) { loseStream(); return; }
      reportGeometry();
    }
    draw();
    if (hid && (!stream || document.hidden || !streamRect())) closeHid('closed');
    if (document.hidden) {
      hidWasHidden = true;
    } else {
      if (hidWasHidden) {
        hidWasHidden = false;
        resetHidRetry();
      }
      if (stream && streamRect()) ensureHidSocket();
    }
  }
  window.touchInput = (key, c) => {
    if (key !== id) return;
    if (isFramed && !refreshFrameProjection()) {
      if (stream) loseStream();
      else draw();
      return;
    }
    if (c.op === 'native' || c.op === 'remote') {
      nativeMode = c.op === 'native';
      if (nativeMode) {
        arrow.style.display = 'none';
      } else {
        resetHidRetry();
        draw();
      }
      if (!document.hidden && stream && streamRect()) ensureHidSocket();
      return;
    }
    if (c.op === 'up') { buttonUp(); return; }
    if (c.op === 'hide') {
      release();
      enabled = false;
      closeHid('closed');
      resetHidRetry();
      draw();
      return;
    }
    if (c.op === 'show') {
      enabled = true;
      draw();
      if (!document.hidden && stream && stream.isConnected && streamRect()) ensureHidSocket();
      return;
    }
    if (!stream?.isConnected) scan();
    if (!stream) return;
    const vr = streamRect();
    if (!vr) { loseStream(); return; }
    ensureHidSocket();
    if (isFramed) reportGeometry();
    if (c.op === 'keyDown' || c.op === 'keyUp') {
      const code = hidCode(c.button);
      if (code) {
        if (c.op === 'keyDown') keyDown(code);
        else keyUp(code);
      }
      return;
    }
    if (c.op === 'keys') { shortcut(c.codes); return; }
    enabled = true;
    if (c.op === 'point' || c.op === 'preview') {
      if (!setFromViewport(vr, c)) { loseStream(); return; }
    }
    if (c.op === 'move') {
      if (cx === null || cy === null) clientPoint(vr);
      const z = window.visualViewport?.scale || 1;
      const scaleX = frameProjection ? frameProjection.sx : 1;
      const scaleY = frameProjection ? frameProjection.sy : 1;
      cx = clamp(cx + num(c.x) / (z * scaleX), vr.left, vr.left + Math.max(0, vr.w - 1));
      cy = clamp(cy + num(c.y) / (z * scaleY), vr.top, vr.top + Math.max(0, vr.h - 1));
    }
    if (c.op === 'center') {
      cx = clamp(vr.left + vr.w / 2, vr.left, vr.left + Math.max(0, vr.w - 1));
      cy = clamp(vr.top + vr.h / 2, vr.top, vr.top + Math.max(0, vr.h - 1));
    }
    draw();
    if (c.op === 'preview' || c.op === 'show') return;
    const hidRoute = hidReady() && !(held && held.route === 'dom');
    if (hidRoute) {
      if (c.op === 'point' || c.op === 'move' || c.op === 'center') {
        const p = point(stream);
        if (!p) return;
        if (held && held.route === 'hid') {
          held.clientX = p.clientX; held.clientY = p.clientY;
        }
        sendHidMove(p.clientX, p.clientY);
        return;
      }
      if (c.op === 'down') {
        const p = point(stream);
        if (!p) return;
        if (held) buttonUp();
        if (!sendHidMove(p.clientX, p.clientY)) return;
        held = {el:stream, b:c.button, route:'hid', clientX:p.clientX, clientY:p.clientY};
        if (!sendHidButton(c.button, true)) held = null;
        return;
      }
      if (c.op === 'wheel') {
        const p = point(stream);
        if (!p) return;
        const stepX = hidWheelStep(c.x);
        const stepY = hidWheelStep(c.y);
        if (!stepX && !stepY) return;
        if (!sendHidMove(p.clientX, p.clientY)) return;
        sendHidWheel(stepX, stepY);
        return;
      }
      return;
    }
    const mask = b => [1,4,2][b];
    if (c.op === 'down') buttonUp();
    const p = point(stream);
    if (!p) return;
    if (held) { held.clientX = p.clientX; held.clientY = p.clientY; }
    emitAt(stream,'mousemove',0,held ? mask(held.b) : 0,0,p.clientX,p.clientY);
    if (c.op === 'down') {
      held = {el:stream,b:c.button,route:'dom',clientX:p.clientX,clientY:p.clientY};
      emitAt(stream,'mousedown',c.button,mask(c.button),0,p.clientX,p.clientY);
    } else if (c.op === 'wheel') emitAt(stream,'wheel',0,0,c.y,p.clientX,p.clientY,c.x);
  };
  window.touchViewport = (viewport) => {
    const x = Number(viewport?.x), y = Number(viewport?.y);
    const width = Number(viewport?.width), height = Number(viewport?.height);
    const zoom = viewport?.zoom === undefined ? 1 : Number(viewport.zoom);
    if (!Number.isFinite(x) || !Number.isFinite(y) ||
        !Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0 ||
        !Number.isFinite(zoom) || zoom <= 0) return;
    nativeViewport = {x, y, width, height, scale: zoom};
    resetHidRetry();
    scan();
  };
  addEventListener('pagehide', () => {
    release(); closeHid('closed'); resetHidRetry();
    stream = null; enabled = false; lastGeometry = ''; known.el = null; known.tag = '';
    restoreFooters(); draw();
    receiver.postMessage({id,ready:false});
  });
  addEventListener('blur', release);
  addEventListener('resize', scan);
  addEventListener('scroll', scan, true);
  const viewport = window.visualViewport;
  if (viewport && viewport.addEventListener) {
    viewport.addEventListener('resize', scan);
    viewport.addEventListener('scroll', scan);
  }
  document.addEventListener('visibilitychange', scan);
  if (isFramed && topWindow) {
    try {
      topWindow.addEventListener('resize', scan);
      topWindow.addEventListener('scroll', scan, true);
      const topViewport = topWindow.visualViewport;
      if (topViewport && topViewport.addEventListener) {
        topViewport.addEventListener('resize', scan);
        topViewport.addEventListener('scroll', scan);
      }
    } catch (e) {}
  }
  setInterval(scan, 550);
  scan();
})();

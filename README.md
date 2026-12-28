# GLKVM Touch

非官方 iOS 16+ KVM 触控客户端（Swift / UIKit）。当前版本 **0.4.0（构建 20）**。

## 中文

### 原生视频传输：Direct H.264 与 WebRTC

- 本地连接与设备中继默认使用原生视频会话，不加载 WKWebView。管理密码面板提供紧凑的 **视频传输** 分段选择：**自动** / **Direct H.264** / **WebRTC**。
- **自动（默认）**先尝试 Direct H.264。遇到不支持的协商格式、解码器错误、WebSocket 错误或首帧超时（约 8 秒）时，自动改用 WebRTC 恰好一次；复用同一个已认证客户端与设备令牌，不重新登录、不重试密码、不循环，也不会静默切到 WebKit。WebRTC 保留原有 20 秒首帧超时。
- 手动选择会保存在本机 `UserDefaults`（不含账号、令牌等标识）并固定生效：手动 Direct 不会回退到 WebRTC；手动 WebRTC 不会尝试 Direct；失败后重试面板保留选择，并继续提供显式「使用网页版（WebKit）」。
- 状态、错误消息、连接传输标签与脱敏日志均以**实际生效的传输**为准（`原生 Direct H.264` 或 `原生 WebRTC`）；登录与传输协商完成前显示中性的「原生视频」。
- Direct H.264 使用同源 `wss://<host>/api/media/ws`（同一设备令牌经查询参数、Cookie 与 `token` 头认证，临时 URLSession、禁用缓存与重定向、不绕过 TLS），解析 `media` 协商消息中的 `h264`（允许仅含 `profile_level_id`），发送 `start` 请求后接收带 `[1, keyFlag, ...Annex B]` 头的视频消息。协商成功后每秒发送 `[0]` 心跳，`[255]` 回应重置丢失计数，连续丢失 5 次判定连接超时。
- 视频由独立 Swift 实现解析 3/4 字节 Annex B 起始码、提取 SPS/PPS、按需等待 IDR、重建参数集与 `CMSampleBuffer`，再经 VideoToolbox 解码并以 `AVSampleBufferDisplayLayer` 显示真实像素；有界队列会丢弃超限帧并在下一个 IDR 重新同步。输入继续复用同源 `/api/ws` 事件回退通道、`NativeHIDMapper`、首帧尺寸与输入就绪门控、几何/缩放/裁剪/键盘/指针逻辑。Direct 成功不会请求 TURN 或创建 Janus/WebRTC。
- 设备中继在登录前先对原始已校验入口 URL 做一次 HTTPS GET（保留原始 query、去掉 fragment，不发送密码、云令牌或云端头，禁用缓存）。仅手动跟随少量同源 GET 重定向，跨源、降级、带用户信息或超限重定向立即中止；后续设备请求不再携带入口 query。重定向与后续 `/api/auth/login` 的一次 POST 会带上 `Origin` 与无 query 的根 `Referer`；POST 不跟随重定向、不重放。
- 登录响应支持既有的 `ok:true` JSON `result.token`，也支持仅限该登录响应且格式合法的 `auth_token` Set-Cookie 回退；拒绝错误结果、两步验证、HTML、无效/含控制字符的令牌。界面区分 429、401/403、3xx/5xx、HTML 网关、非 JSON、缺少令牌等情形并给出中文提示；中继网关异常时请返回设备列表重新打开设备，或使用 WebKit。临时路由 Cookie 仅保存在当前原生会话内存中，按同源域/路径/过期时间/HTTPS（含 wss 镜像）筛选，不写入共享 Cookie 存储或磁盘，并始终排除 `auth_token`。
- 密码输入框右侧提供明确的 **显示 / 隐藏** 按钮（眼睛图标 + 中文文字，深青色高对比度，44pt 高、约 82pt 宽，不挤压文本/占位符），切换时保留文本与光标；离开前台或提交登录时（无论成功失败）都会重新隐藏密码。

### 新自适应触控板

- 实时桌面默认使用**透明全屏相对触控板**：单指滑动移动指针，基于时间戳计算速度并做有界加速（慢速精细微调、快速滑动加速），松手立即停止，无惯性。标准小型桌面箭头固定为 12×20pt，独立于任何控制条；进入实时桌面时默认居中，始终裁剪在可见真实画面内，支持缩放、平移与框选裁剪后的四角。
- 轻点点击**当前指针位置**，连续轻点两次双击；长按约 0.4 秒后按住左键，随后拖动可连续移动指针，结束或取消时可靠释放左键。
- 右侧边缘拇指高度有 44pt 可点的炭色小手柄与薄荷色箭头（展开/收起时箭头翻转），可展开约 40% 短边宽度（最小 150pt）的单行浅弧形紧凑玻璃条，仅包含相邻的柔和半透明 L/R 分段与薄荷色 ↕ 滚动分段；所有可点区域均不小于 44pt，交互期间不会自动收起，空闲 4 秒后收起。L/R 按下即按下对应鼠标键，按住拖动继续相对移动指针，松手/取消释放；↕ 按住后按垂直位移变速滚动：带死区、远离起点加速并持续自动滚动，拉回起点减速停止，越过起点即反向。高度不足或非竖屏不显示底部控制条。
- 竖屏且真实画面下方留有大块黑边时，自动在未使用的底部黑区显示独立的石墨色点阵笔记本式触控板：宽 L/R 位于下方，细滚动条在右侧，不覆盖真实画面，也不重复显示紧凑弧形条；其余情况使用紧凑全屏模式。设置中的「左手模式」会镜像手柄、控制条及 L/R/滚动条布局。
- 单指轨道支持双指轻点打开高对比度快捷菜单、双指拖动平移、双指捏合缩放。需要绝对定位时，可通过悬浮鼠标按钮或菜单切换到**直接触摸**：在画面上轻点会在该绝对位置只发送一次点击，并继续支持缩放/平移/裁剪与阻止输入区域；登录页与表单不受触控板覆盖影响。
- 可选的**长按放大镜**只在长按拖动时显示，位于指针上方并限制在可见桌面内，带精细中心准星；只显示真实渲染像素（WebKit 使用按当前缩放换算裁剪范围并限制边缘的 `takeSnapshot`，Direct H.264 使用最新解码 `CVPixelBuffer`，WebRTC 通过独立 `RTCVideoRenderer` 在内存中仅保留最新一帧并裁剪 `RTCCVPixelBuffer`/I420），共享 `CIContext` 异步更新、丢弃过期结果、不显示占位图，关闭会话时清空缓存且不写入磁盘。
- 切换传输/页面、打开键盘、旋转、裁剪、画面丢失、外接键鼠模式或打开菜单时，触控板会隐藏或取消进行中手势、释放已按住的键并停止滚动/空闲计时器。外接键鼠模式与紧凑嵌入式键盘保持可用。设置仅保留指针灵敏度、滚动速度、左手模式与长按放大镜；快捷菜单使用更大图标、更高对比度与清晰文字。

### WebKit 回退、加载遮罩与同源输入通道

- 原生会话失败或手动选择时仍可切换到 WebKit；完整网页模式始终可显式开启。
- 仅真实设备（本地或设备中继）的 WebKit 默认桌面模式使用**不透明纯黑加载遮罩**：从导航开始覆盖网页与白色加载画面/底栏，直到检测到有效裁剪桌面布局并应用；一旦检测到可见密码框、表单、登录/错误对话框或提示，会尽快显示网页，登录界面经 SPA 更新消失而画面尚未就绪时重新隐藏。等待超过约 8 秒仍无法判断时会自动显示网页，菜单中始终提供「显示完整网页」作为手动出口。练习模式与云门户不受遮罩影响。
- 在受信任的本地/设备中继页面中，只有在识别到有效实时画面后才由 `bridge.js` 建立同源 `wss://<location.host>/api/ws?stream=false`（使用浏览器正常认证 Cookie，不读取令牌或页面 Cookie、不劫持页面 WebSocket、不连接其他源）。完成 `ping` 与 `pong`/`loop` 握手确认后，鼠标移动、按键、滚轮改用与 `NativeHIDMapper` 一致的 JSON 事件（相对完整画面矩形归一化为有符号 16 位坐标，滚轮步长一致）；握手超时、断开、页面隐藏/离开、画面丢失时关闭连接并回退到原有 DOM 合成事件。已按下的 DOM 手势不会在 Socket 就绪瞬间被重复发送；隐藏/失去焦点时释放。键盘流程保持不变。通道状态仅以脱敏类型记录。
- 练习页与核心触控/拖放/滚动行为保持兼容，WebKit 触控几何、缩放/裁剪映射、footer 隐藏与 DOM 回退测试继续保留。

### 诊断、测试与限制

- 运行日志只记录脱敏的枚举、状态码与分类（例如中继引导状态、设备登录认证类别、Direct/WebRTC 实际传输、首帧/输入通道、WebKit 同源输入通道状态与加载遮罩状态），不记录 URL、query、Cookie/令牌、密码、SDP、输入坐标或服务器原始内容。
- 验证命令：`node --test Tests/bridge.test.cjs` 与 `git -c core.safecrlf=false diff --check`；CI 只运行 JS bridge 测试、无签名 arm64 设备构建、IPA 校验与校验和验证，不运行模拟器测试或预览上传。Swift XCTest 源码保留在 `Tests/` 中，可在本地 Xcode 中单独运行，覆盖传输选择持久化与回退策略、Direct 协议协商/心跳/畸形与截断消息、Annex B/SPS/PPS/关键帧/参数集变化、真实 VideoToolbox 解码内置两帧合成流及尺寸、解码队列上限与恢复、连接/解码清理、触控板加速/滚动/布局/镜像/取消/放大镜、中继引导与 Cookie 作用域、登录分类与 `auth_token` 回退、密码显示按钮、触控板集成与加载遮罩策略。
- **限制**：Direct H.264 与 WebRTC 路径目前仅传输视频，不包含音频；尚未在物理 RM10 设备上完成最终实机验证（本地与离线测试不代表真机网络/证书/设备网关行为）；云门户页面与练习模式不使用设备加载遮罩。Direct H.264 的协议事实参考了 [stream_media.js](https://github.com/gl-inet/glkvm/blob/3e8dd23c4bd638a4650433664cc3b0f3b4d29395/web/share/js/kvm/stream_media.js) 的公开行为，本项目为独立实现，未复制官方源码。

### 许可、构建、签名与公开用法

- 根目录 `LICENSE` 为非商用源码共享许可 1.0，并作为 App 资源附带；原生 WebRTC 使用 `stasel/WebRTC` 159.0.0，其 BSD 许可与声明见 `App/Resources/WebRTC-LICENSE.txt`，第三方组件保留各自条款。本项目与 GL.iNet、WebRTC 项目均无隶属关系。
- 构建需要 macOS、Xcode（支持 iOS 16 或更新）与 XcodeGen：运行 `xcodegen generate` 后打开生成的工程，使用自己的 Team、Bundle ID 与描述文件签名；不要提交证书、私钥或真实账号。重签无签名 IPA 时须一并签名内嵌的 `Frameworks/WebRTC.framework`。仓库 CI 只运行 JS bridge 测试（Node）、无签名 arm64 设备构建与校验和验证，并产出无签名 IPA 与校验文件；不运行任何模拟器测试或预览上传。Swift XCTest 源码保留在 `Tests/` 中，可在本地 Xcode 中单独运行。
- 公开用法：首页可进入国内云登录/设备列表、本地 HTTPS 连接或离线练习。原生登录面板可选择视频传输并显示/隐藏密码；实时桌面默认使用触控板，右侧手柄展开单行紧凑控制条，竖屏有底部黑边时自动显示底部点阵触控板，悬浮按钮或菜单可切换直接触摸、键盘、工具、连接状态、复位、完整网页/WebKit、日志和退出。离线练习完全本地运行，不建立任何云端或设备连接。

## English

### Native video: Direct H.264 and WebRTC

- Local and device-relay connections use a native video session by default without loading a WKWebView. The admin password sheet includes a compact **Video transport** segmented picker: **Automatic** / **Direct H.264** / **WebRTC**.
- **Automatic (default)** tries Direct H.264 first. On an unsupported negotiated format, decoder error, socket error, or first-frame timeout (~8 s) before ready, it falls back to WebRTC exactly once, reusing the same authenticated client and device token without logging in again, retrying passwords, looping, or silently switching to WebKit. WebRTC keeps its 20 s first-frame timeout.
- Manual choices persist locally in `UserDefaults` without identifiers and stay pinned: manual Direct never falls back to WebRTC; manual WebRTC never attempts Direct. Retry reopens the login sheet with the saved choice and keeps the explicit WebKit fallback button.
- Connection labels, status/error text, and sanitized diagnostics reflect the **actual active transport** (`原生 Direct H.264` or `原生 WebRTC`), with a neutral label while login/negotiation is still in progress.
- Direct H.264 uses same-origin `wss://<host>/api/media/ws` with the same device token cookie/header/query, an ephemeral URLSession, no redirects/caches, and no TLS bypass. It accepts the `media` negotiation `h264` entry (including one with only `profile_level_id`), sends `start`, then consumes `[1, keyFlag, ...Annex B]` binary frames. After establishment it sends a `[0]` heartbeat every second; `[255]` resets the missed count, and five missed heartbeats fail the connection.
- An independent Swift parser splits 3/4-byte Annex B start codes, collects SPS/PPS, waits for IDR initially or after parameter-set changes, builds 4-byte AVCC length-prefixed samples, and decodes through VideoToolbox to an `AVSampleBufferDisplayLayer`. Queue depth is hard-bounded for all frames; dropped frames force resynchronization at the next IDR. Input is shared with the authenticated `/api/ws` fallback socket, HID mapper, first-frame/input gating, geometry, zoom/pan/trim, keyboard, and pointer logic. Direct success never fetches TURN or creates Janus/WebRTC.
- For device relays, a single HTTPS GET bootstraps the exact validated entry URL (original query preserved, fragment omitted, no password/cloud headers, no cache). Manual GET redirects are bounded and same-origin only; cross-origin, downgrade, userinfo, or excessive redirects abort. Subsequent device requests never carry the entry query. One `/api/auth/login` POST is sent only after bootstrap succeeds, with `Origin` and a root `Referer` without query; POST is never redirected or replayed.
- Login accepts the existing `ok:true` JSON `result.token`, plus a valid `auth_token` Set-Cookie fallback only on a 2xx `ok:true` JSON login response. Errors, two-factor challenges, HTML, and invalid/control-character tokens are rejected. Distinct Chinese messages cover 429, 401/403, 3xx/5xx, HTML relay, non-JSON, and missing-token cases; for gateway trouble reopen the device from the device list or use WebKit. Session-scoped transient routing cookies stay in memory only, honor same-origin domain/path/expiry and HTTPS/wss matching, never use a shared/global/disk jar, and always exclude `auth_token`.
- Password fields show an explicit **显示 / 隐藏** eye+text control (high-contrast deep teal on the light field, 44 pt high, ~82 pt wide, without clipping text or placeholder). Reveal preserves text/caret; the field remasks on resign-active and on every submit regardless of outcome.

### Adaptive trackpad

- Live desktop defaults to a **transparent full-screen relative trackpad**: one-finger swipes move the pointer with timestamp-based, bounded acceleration (fine control for slow movement, acceleration for fast swipes) and no inertia on release. The standard small desktop arrow is a fixed 12×20 pt and independent of controls; it starts centered, stays clipped to the visible real video, and reaches all corners after zoom/pan/trim.
- Tap clicks the **current pointer**; two taps double-click; long-press (~0.4 s) then drag holds the left button and moves relatively, always releasing reliably on end or cancel.
- A tiny charcoal right-edge handle with a mint chevron at thumb height (≥44 pt hit target, flipping between open and closed) expands a shallow curved single-row strip (~40% of the short side, minimum 150 pt, about 58 pt tall) containing only joined soft translucent L/R segments and a mint ↕ scroll segment, all ≥44 pt, auto-folding only after 4 s idle and never mid-drag. L/R press, drag relatively, and release; the scroll rail uses displacement from the touch origin with a dead zone and auto-scroll rate, slows/stops near the origin, and reverses past it. Held buttons and timers stop on release/cancel.
- In portrait with a large unused black margin below the real video, a distinct graphite dotted laptop-style docked trackpad appears only in that bottom black area with wide L/R underneath and a slim right scroll rail; it never overlaps video and does not duplicate the compact arc. Left-handed mode mirrors handle, strip, and control layout.
- Two-finger tap opens the high-contrast quick menu, two-finger drag pans, and pinch zooms. The floating mouse button or menu toggles **Direct touch**, which sends an absolute tap exactly once and preserves zoom/pan/trim and blocked-input behavior; login pages and forms are unaffected by the trackpad overlay. The optional long-press **loupe** shows real pixels only with a fine center reticle (WebKit zoom-aware clamped cropped `takeSnapshot`, Direct latest `CVPixelBuffer`, WebRTC dedicated in-memory latest-frame `RTCVideoRenderer` cropping `RTCCVPixelBuffer` or I420), uses a shared `CIContext`, is async and stale-safe, never shows a placeholder, and clears on close without disk persistence.
- Switching transport/page, opening the keyboard, rotation, trim, stream loss, hardware input mode, or opening the menu hides or cancels the trackpad, releases held buttons, and cancels scroll/idle timers. Hardware input and the compact embedded keyboard remain available. Settings keep pointer sensitivity, scroll speed, left-handed mode, and the loupe toggle. The quick menu uses larger glyphs, stronger contrast, and clear text.

### WebKit fallback, loading cover, and same-origin input route

- WebKit remains an explicit fallback and full-webpage mode is always an escape hatch. Real-device (local/relay) WebKit default desktop mode uses an **opaque black cover** from before navigation until a valid cropped desktop layout is applied, hiding white web/loading/footer content. Visible password fields, forms, login/error dialogs, or alerts reveal the page promptly, including after SPA updates; if login disappears before a stream arrives the cover returns. After ~8 s without detection the page is revealed automatically, and the menu always offers **Show full webpage**. Practice and cloud landing pages are unaffected. Native views use black backgrounds and WKWebView uses black under-page/scroll/background colors.
- On trusted explicit local/relay pages only, `bridge.js` opens same-origin `wss://<location.host>/api/ws?stream=false` (browser-normal authenticated cookies, no token/cookie reads, no page WebSocket hooks, no off-origin connections) only after a live stream exists. After `ping` is confirmed by `pong` or `loop`, mouse move/button/wheel use KVMD JSON events with signed Int16 coordinates normalized to the full stream rect and the same wheel step as `NativeHIDMapper`. Handshake timeout, disconnect, hide, loss, blur, and pagehide release held state and fall back to legacy DOM synthetic events; a DOM-held gesture stays on the DOM route if the socket becomes ready mid-gesture. Keyboard handling is unchanged. Typed sanitized route status is reported without affecting surface readiness.

### Diagnostics, tests, and limitations

- Diagnostics record only sanitized enums/status codes/categories (relay bootstrap, device-auth category, actual Direct/WebRTC transport, first-frame/input, WebKit HID route, loading-cover state); no URLs, query strings, cookies/tokens, passwords, SDP, coordinates, or raw server contents are logged.
- Validation: `node --test Tests/bridge.test.cjs` and `git -c core.safecrlf=false diff --check`; CI runs only the Node bridge tests, unsigned arm64 device build, IPA validation, and checksum verification, with no simulator tests or preview uploads. Swift XCTest sources remain in `Tests/` for running locally in Xcode, covering transport persistence/fallback policy, Direct negotiation/heartbeat/malformed and truncated binary input, Annex B/SPS/PPS/keyframe/parameter-set parsing, real VideoToolbox decoding of the embedded synthetic two-frame stream and dimensions, bounded queue recovery, timeout/cleanup, trackpad acceleration/scroll/layout/mirroring/cancel/loupe, relay bootstrap and cookie scoping, failure classification and `auth_token` cookie fallback, password reveal, trackpad integration, and loading-cover policy.
- **Limitations**: Direct H.264 and WebRTC are video-only (no audio); final verification on physical RM10 hardware is still pending (local/offline tests do not prove real-device network, certificate, or gateway behavior); cloud landing and practice pages do not use the device loading cover. Direct protocol facts were implemented independently from the public behavior observed in [stream_media.js](https://github.com/gl-inet/glkvm/blob/3e8dd23c4bd638a4650433664cc3b0f3b4d29395/web/share/js/kvm/stream_media.js); no official source code was copied.

### License, build, signing, and public usage

- The root `LICENSE` is the Noncommercial Source-Sharing License 1.0 and is bundled as an app resource. Native WebRTC uses `stasel/WebRTC` 159.0.0; its BSD license and notice are in `App/Resources/WebRTC-LICENSE.txt`, and third-party components keep their own terms. This project is independent of GL.iNet and the WebRTC project.
- Building requires macOS, Xcode (iOS 16 or newer SDK), and XcodeGen: run `xcodegen generate`, open the generated project, and sign with your own Team, Bundle ID, and provisioning profile. Never commit certificates, private keys, or real accounts. Re-signing an unsigned IPA must also sign the nested `Frameworks/WebRTC.framework`. Repository CI runs only the Node bridge tests, unsigned arm64 device build, and checksum verification, and publishes the unsigned IPA plus checksum; it runs no simulator tests and uploads no previews. Swift XCTest sources remain in `Tests/` for local Xcode runs.
- Public usage: the home screen offers China cloud sign-in/device list, local HTTPS connection, and offline practice. The native login sheet includes the video transport picker and show/hide password control. Live desktop defaults to the trackpad; the right-edge handle opens the shallow single-row strip, and portrait black bottom margins automatically show the docked dotted trackpad. The floating button or menu toggles Direct touch and opens keyboard, tools, connection status, reset, full webpage/WebKit, logs, and exit. Offline practice runs entirely locally and opens no cloud or device sockets.

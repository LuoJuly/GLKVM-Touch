# GLKVM Touch 安卓预览版

支持 Android 8.0 及以上。请使用近期的 Android System WebView。当前版本用原生页面管理设备，在应用内打开设备控制台，复用 iOS 的网页输入代码。首次使用可先点「鼠标练习」，无需连接设备。

## 连接与操作

- 局域网支持内网 IPv4 或 `.local` 主机名，可选 HTTPS 端口。设备证书需要受系统信任并与地址匹配。证书错误会中止连接。
- 云端从 `https://glkvm.cn/` 进入，按网页提示登录。上方的原生导航栏显示来源，点来源可以看完整地址。点「退出」会关闭页面，退出账号请使用网页的注销功能。
- 应用在本地保留最近 10 台设备的地址、别名和置顶状态。长按设备或点右侧菜单可改名、置顶和移除。移除最近记录不会清理网站 Cookie。
- 识别远程画面后默认直接触摸，轻点左击，长按或双指轻点右击。双指同向滑动滚动。「更多操作 → 触控设置」可切换触控板、调节指针速度与虚拟鼠标不透明度，或设置防误触及自动收起。
- 锁和鼠标可沿右侧一起上下拖动。虚拟鼠标打开时默认收起，拖动九点区移动指针，展开后可按住左键拖动、右击和滑动滚轮。点远程画面仍能直接点击。
- PC 键盘的 26 个字母键等宽等高。数字键长按预览符号，松开提交。依次点修饰键和目标键组成组合键。另有快捷键、数字和功能键页。
- 点右侧 Wi-Fi 图标查看实时输入通道和画面分辨率。「输入往返」只测量键鼠通道的 ping 与 pong 间隔，不含视频延迟。没有有效回包时显示「—」。WebSocket 握手超过 8 秒会中止该次尝试，回退到网页事件时可点「重新连接输入」，无需刷新视频页面。
- 如需操作原网页，可点「更多操作 → 显示完整网页」，再点鼠标按钮返回触控层。

应用仅申请网络权限，不向网页暴露原生 Java 对象。当前仅在允许的顶层网页内识别视频、画布或图像，登录流程、跨域子框架和实际输入能力受设备固件与 WebView 支持情况影响。尚未接入 iOS 版的原生串流、EDID、录屏、OCR、虚拟盘传输等功能。

## 构建和检查

在完整仓库的 `android` 目录使用 JDK 17、Android SDK 36 和项目的 Gradle Wrapper。Gradle 会从上一级目录取用 `App/Resources` 中的网页资源、应用图标及 `shared/console.js`，不用手动复制。

```powershell
.\gradlew.bat testDebugUnitTest lintDebug assembleDebug
```

调试包生成在 `app/build/outputs/apk/debug/app-debug.apk`。正式分发前需使用自己的发布签名。

从仓库根目录运行以下命令。交互测试需要 Playwright 和 Chromium，在已安装 Edge 的 Windows 上可设置 `CHROME_CHANNEL=msedge`。最后一项读取 Gradle 生成的资源，需先完成构建。

```sh
node --test Tests/bridge.test.cjs
node --test Tests/mobile-console.test.cjs
node android/tools/console-smoke.cjs
```

离线测试使用本地拦截的页面，模拟 WebSocket 握手、超时、网络恢复与网页事件回退。真机测试仍需覆盖可信证书设备登录、视频首帧、断网重连、横竖屏切换，以及对被控电脑实际发送键鼠事件。

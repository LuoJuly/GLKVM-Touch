<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/Icon.png" width="76" alt="GLKVM Touch app icon">

# GLKVM Touch

**English** · [简体中文](README.md) · [Quick start](#quick-start) · [Desktop controls](#desktop-controls) · [Build and license](#build-and-license)

GLKVM Touch is an unofficial GLKVM client for phones and tablets. Control a remote desktop with touch gestures, a virtual mouse and an on-screen keyboard. Both apps offer offline practice without a KVM device.

| Platform | Connection options | Guides |
| --- | --- | --- |
| **iPhone / iPad** · iOS / iPadOS 16+ | LAN or China cloud via Direct H.264, WebRTC or WebKit | [Technical details](docs/details.en.md) · [Feature comparison (Chinese)](docs/feature-comparison.md) |
| **Android preview** · Android 8.0+ | LAN, China cloud, Direct H.264, WebRTC and web console | [Android guide](android/README.md) · [iOS comparison](docs/android-parity.md) (Chinese) |

![Local connection, a zoomed desktop with Restore at top left, and the remote keyboard in dark mode](docs/preview.png)

*iOS interface illustration showing local connection, desktop controls in light mode and the PC keyboard in dark mode, from left to right.*

![Tap a folder directly, slide to move the pointer in trackpad mode, or expand the virtual mouse to use the buttons and wheel](docs/controls.en.png)

*Android controls on a sample desktop. Circles mark touch points and the dotted arrow shows a swipe. Direct touch is the default. Select trackpad in More → Touch Settings or tap the mouse icon to open the virtual mouse.*

## Quick start

### Android preview

1. Download the debug-signed APK from [Releases](https://github.com/LuoJuly/GLKVM-Touch/releases). Keep Android System WebView up to date. Debug signing keys may change between builds. Save your device details before uninstalling an older build. Tap 鼠标练习 to try the controls offline.
2. Tap 查找本地设备 or enter a private IPv4 address or `.local` hostname with an optional port and tap 远程桌面与设备管理. The HTTPS certificate must match the address and be trusted by Android. For remote access, sign in under 国内云设备 and select a device.
3. Sign in as the device administrator and tap 打开远程桌面. Automatic mode tries Direct H.264, then WebRTC. A web console is available for devices requiring additional verification or incompatible WebView versions.

### iPhone and iPad

1. On the same network, use Local to discover a device or enter its IP address or `.local` hostname. Use HTTPS with a trusted certificate. For remote access, sign in to the China cloud service and choose a device.
2. Enter the device password for `admin`. Remember Password uses the local Keychain. Local shows three entries with favorites first. Check Connection tests reachability only. Removing an entry keeps its password.
3. Choose a video transport. Automatic tries Direct H.264 first and falls back to WebRTC once. Select WebKit to use the web console.

Home Settings offers offline practice, appearance, logs and an optional app lock. When enabled, returning from the background requires authentication. In Apple Shortcuts, choose “连接已保存的设备” and select a saved local device.

## Desktop controls

### Android controls

| Task | Action |
| --- | --- |
| Click and scroll | Tap to left-click, hold or tap with two fingers to right-click, and swipe vertically with two fingers to scroll. Under 更多操作 → 触控设置, switch between direct touch and trackpad, adjust pointer and scroll speed or toggle accidental touch filtering. |
| Zoom and pan | Pinch to zoom and pan with three fingers. Tap Restore to fit the desktop. Lock freezes the current view. |
| Use the virtual mouse | Tap the mouse icon. Drag the nine dots to move the pointer or tap them to left-click. Expand the chevron for buttons and the wheel. Direct taps still work. The lock and mouse buttons move together along the right edge. |
| Type and use shortcuts | Hold a number or punctuation key to preview its alternate symbol. Release to type or slide off to cancel. Backspace and arrow keys repeat when held. Enable an external keyboard under 更多操作. |
| Copy or save a screenshot | Tap 截图 in the top bar. Choose 复制图片 to paste into a compatible Android app or 保存 PNG to save a file. The two clipboards do not sync. |
| Dismiss controls | Android Back dismisses panels, the keyboard and the virtual mouse one layer at a time. Tap 退出 to end the session immediately. |
| Display and capture | Open 画面与媒体 to switch streams, rotate or record. Capture the desktop and select a region for offline OCR. |
| Device and files | Open 设备 for EDID, encoding and mouse settings, read-only disc images or a temporary USB drive. |
| Limit touch input | Unlock the view, open 更多操作 → 框选画面范围 and drag to select an area. Tap 恢复自动 to use the detected bounds again. |
| Organize shortcuts | Open 更多操作 → 组合键与收藏 to reorder, edit or favorite shortcuts and add named phrases. Preview each phrase before sending it. |
| Diagnose slow streams | Open 趋势与诊断 in the Wi-Fi panel for up to 60 samples of round-trip time, bitrate, frame rate and packet loss. Enable local event logging in Settings to export a diagnostic log. |

Android 0.3.0 prefers native H.264 hardware decoding and WebRTC rendering. A local WebView handles touch input, keyboard controls and fallback decoding. Hardware acceleration, upstream media, background audio and virtual storage depend on the device and firmware. Physical device testing is still pending.

### iPhone and iPad controls

| Task | Action |
| --- | --- |
| Zoom, pan and fit | Pinch to zoom and drag with three fingers to pan. When the desktop extends beyond the viewport, tap Restore (恢复) at the top left to center the entire desktop and keep the cursor on the same remote point. The button disappears when the desktop fits. |
| Click, drag and scroll | Tap or double-tap with one finger. Hold still and release or tap with two fingers to right-click. Press briefly and move to drag. Swipe with two fingers to scroll. |
| Switch touch modes | Direct Touch is the default. Open More → Touch Settings to select Trackpad or enable an external keyboard and mouse. The pointer appears in Trackpad and while using the virtual mouse. Touch stays active with external input. |
| Use the virtual mouse | Tap the mouse at the top right, then the chevron for L/R and the wheel. Tap the desktop to click a target or the nine dots to click at the pointer. Tap × to close. The lock and mouse buttons dock independently along the right edge. |
| Lock the display | The padlock shows the current state. Locking freezes local zoom and pan, hides Restore, and enables direct touch and Windows gestures. Pinching sends Ctrl + wheel to the remote app. |
| Enter text and shortcuts | Swipe left on PC for function keys, or hold and release a key for its alternate symbol. Numbers opens the keypad. Shortcuts supports favorites, custom combinations and text previews. |
| Capture the desktop | In native sessions, crop a screenshot before copying, sharing or using Live Text. Record Desktop captures the full remote frame without audio. Recording stops in the background. Save via the share sheet before disconnecting. |
| Paste and transfer files | In a native session, open More → Paste & File Transfer → Paste to Computer. Preview the text or image before sending. The two clipboards do not sync. |
| Check network quality | Tap Wi-Fi → Trends & Diagnostics to view samples or enable a performance overlay. Automatic bitrate requires confirmation and changes the device setting. The last bitrate remains in effect when adjustment stops. |
| Display resolution (EDID) | After reading the current EDID, Session Settings lists device presets first, then adds local presets with distinct EDID data. All 25 local profiles covering 17 resolutions remain available if the device list is missing. You can also paste a hexadecimal EDID. |

EDID options include 3840×2160 (4K) at 30 Hz and 3440×1440 at 50 Hz. The AOC 1080p profile defaults to about 90 Hz. Select 120 Hz manually on the computer if supported. Display refresh rate and stream frame rate are independent. Compatibility depends on the computer, KVM model and firmware. An incompatible setting can cause a black screen. The app asks before writing. A matching readback confirms only that the device saved the profile. For a recognized device, the app backs up a valid current EDID before writing. Select Restore Previous EDID and confirm to write it back. A blank factory value cannot be restored.

Paste & File Transfer works without installing software on the computer.

- **Type text** by focusing the target field on the computer and selecting a US keyboard layout. HID types one line of up to 1,024 printable ASCII characters without pressing Enter.
- **Send as a file** for longer, multiline or non-ASCII text (UTF-8) and images (PNG), up to 16 MiB per item. Images are limited to 32 megapixels. Confirm the ISO upload, then open the file on the computer’s read-only CD drive. Ejecting leaves the ISO on the KVM. Delete it there when finished.
- **Temporary USB drive** supports both directions. Send one file up to 15 MiB, or mount a blank drive and copy files into its root on the computer. Safely remove it on the computer, eject it in the app, then tap the image to retrieve files. Manually delete temporary drives and clipboard ISOs during the session that created them.
- **Web file sharing** supports larger transfers or folders on compatible firmware. Switching ends the native session.

More → Touch Settings offers virtual mouse opacity, accidental touch filtering and toolbar customization. The bottom-right toolbar stays visible by default. Reorder or hide items, or enable automatic collapse after six seconds. Portrait and landscape layouts are saved per device.

On native connections, Session Settings controls rotation, scaling, streaming, EDID and HDMI OUT privacy. Restore switches Original Pixel to Adaptive if the desktop would otherwise remain cropped.

- More → Device & Media groups audio/video, input, files and power. Under Input, Absolute Mouse sends coordinates and Relative Mouse sends movement deltas independently of touch mode. Picture in Picture requires system support and both microphone and camera forwarding turned off. Direct H.264 carries video only.
- Show Full Webpage is available only in WebKit. The remote computer receives US keyboard codes. For Chinese input, enable Pinyin on the computer, type with the English keyboard on your phone and select candidates on the computer.

Temporary drive access, EDID recovery, Picture in Picture, recording and App Lock still need testing on physical devices and target firmware. See [limitations](docs/details.en.md).

## Build and license

- **Android** · The [APK workflow](.github/workflows/apk.yml) runs tests and lint on pushes to `main` or manual runs, then uploads a debug-signed APK and SHA-256 checksum. Local builds require JDK 17 and Android SDK 36. From the `android` directory of the full checkout, run `./gradlew assembleDebug` or `.\gradlew.bat assembleDebug` on Windows. Install `app/build/outputs/apk/debug/app-debug.apk` on your device.
- **iOS / iPadOS** requires Xcode and XcodeGen on macOS. Run `xcodegen generate`, then sign with your own Team, Bundle ID and provisioning profile. The [build workflow](.github/workflows/ipa.yml) produces an unsigned IPA and a SHA-256 checksum. When re-signing, sign the embedded `Frameworks/WebRTC.framework` as well.

This project is independent of GL.iNet and the WebRTC project. It uses the [Noncommercial Source-Sharing License 1.0](LICENSE). Third-party terms apply separately. See the [WebRTC notices](App/Resources/WebRTC-LICENSE.txt).

## ☕ Buy me a coffee

I’m [LuoJuly](https://github.com/LuoJuly), the maintainer of GLKVM Touch. If the app helped you fix a computer remotely or made it easier to use from your phone, you can buy me a coffee to support development and device testing.

| WeChat Pay · 七月(\*\*奇) | Alipay · 3D打印小世界 |
| :---: | :---: |
| [<img src="App/Resources/coffee_wechat.png" alt="LuoJuly’s WeChat Pay QR code" width="180">](App/Resources/coffee_wechat.png) | [<img src="App/Resources/coffee_alipay.png" alt="LuoJuly’s Alipay QR code" width="180">](App/Resources/coffee_alipay.png) |
| [View full-size WeChat code](App/Resources/coffee_wechat.png) | [Open Alipay](https://qr.alipay.com/2m610324rhm8pk2xfrsbmee) |

From Settings → Buy me a coffee (设置 → 请我喝杯咖啡), select Alipay and tap Open Alipay (打开支付宝). For WeChat or if the link fails, save the corresponding QR code and select it from your photos in the payment app’s scanner. Check the recipient before paying. Contributions are optional and have no effect on downloads, features or updates. [Bug reports](https://github.com/LuoJuly/GLKVM-Touch/issues) and device test results are just as welcome.

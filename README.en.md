<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/Icon.png" width="76" alt="GLKVM Touch app icon">

# GLKVM Touch

**English** · [简体中文](README.md) · [Quick start](#quick-start) · [Desktop controls](#desktop-controls) · [Documentation](docs/details.en.md)

Control a GLKVM desktop from your iPhone or iPad with gestures, a virtual mouse and an on-screen keyboard. This unofficial client requires iOS or iPadOS 16 or later.

![Local connection, a zoomed desktop with Restore at top left, and the remote keyboard in dark mode](docs/preview.png)

*UI illustration showing local connection, desktop controls in light mode and the PC keyboard in dark mode, from left to right.*

## Quick start

1. On the same network, use Local to discover a device or enter its IP address or `.local` hostname. Use HTTPS with a trusted certificate. For remote access, sign in to the China cloud service and choose a device.
2. Enter the device password for `admin`. Remember Password stores it in the local Keychain. Local shows the three most recent devices first. Tap a saved device to reconnect or use its menu to rename or remove the entry. Removing an entry keeps the Keychain password.
3. Choose a video transport. Automatic tries Direct H.264 first and falls back to WebRTC once. Select WebKit to use the web console.

Try gestures without hardware under Settings → Offline Practice. Home Settings also offers System, Light and Dark appearance and sanitized logs.

## Desktop controls

| Task | Action |
| --- | --- |
| Zoom, pan and fit | Pinch to zoom and drag with three fingers to pan. When the desktop extends beyond the viewport, tap Restore (恢复) at the top left to center the entire desktop and keep the cursor on the same remote point. The button disappears when the desktop fits. |
| Click, drag and scroll | Tap or double-tap with one finger. Hold still and release or tap with two fingers to right-click. Press briefly and move to drag. Swipe with two fingers to scroll. |
| Switch touch modes | Direct Touch is the default. Open More → Touch Settings to select Trackpad or enable an external keyboard and mouse. The pointer appears in Trackpad and while using the virtual mouse. Touch stays active with external input. |
| Use the virtual mouse | Tap the mouse at the top right to open the translucent controller. Tap the arrow to show L/R and the wheel. Tap the desktop to move the pointer there and click. Tap the nine-dot pad to click at the current pointer. Tap × to restore the previous touch mode. Drag the lock and mouse buttons separately to reposition them along the right edge for this session. |
| Lock the display | The padlock shows the current state. Locking freezes local zoom and pan, hides Restore, and enables direct touch and Windows gestures. Pinching sends Ctrl + wheel to the remote app. |
| Enter text and shortcuts | Swipe left on PC for function keys and right to return. Tap for the main character or hold until the key changes, then release to type the alternate symbol. Scroll Shortcuts to see all 18 combinations. Select System for the iOS keyboard. |
| Capture the desktop | In a native session, open More → Screenshot to copy the image locally, retake it or share it. Check the full frame first, including areas outside your zoomed view. Devices with Live Text also support text selection and copying the full transcript. |
| Paste and transfer files | In a native session, open More → Paste & File Transfer → Paste to Computer. Preview the text or image before sending. The two clipboards do not sync. |
| Adjust streaming | In Session Settings choose a supported streaming preset or target frame rate. Review the settings before applying. Presets preserve resolution and EDID. |
| Display resolution (EDID) | After reading the current EDID, Session Settings lists device presets first, then adds local presets with distinct EDID data. All 25 local profiles covering 17 resolutions remain available if the device list is missing. You can also paste a hexadecimal EDID. |

EDID options include 3840×2160 (4K) at 30 Hz and 3440×1440 at 50 Hz. The AOC 1080p profile defaults to about 90 Hz. Select 120 Hz manually on the computer if supported. Display refresh rate and stream frame rate are independent. Compatibility depends on the computer, KVM model and firmware. An incompatible setting can cause a black screen. The app asks before writing. A matching readback confirms only that the device saved the profile.

Paste & File Transfer works without installing software on the computer.

- **Type text** by focusing the target field on the computer and selecting a US keyboard layout. HID types one line of up to 1,024 printable ASCII characters without pressing Enter.
- **Send as a file** for longer, multiline or non-ASCII text (UTF-8) and images (PNG), up to 16 MiB per item. Images are limited to 32 megapixels. Confirm the ISO upload, then open the file on the computer’s read-only CD drive. Ejecting leaves the ISO on the KVM. Delete it there when finished.
- **Two-way file sharing** ends the native connection and opens the device webpage. On supported firmware, choose Virtual Media → Mount to Remote → File Sharing to exchange files through the GLKVM drive. Stop sharing before downloading.

The translucent toolbar stays at the bottom right until you collapse it with ×. Tap Wi-Fi for Connection Status. Native sessions show HDMI, mouse, keyboard, audio, video format, EDID, bitrate, frame rate, packet loss, latency and transport. Frame dimensions appear separately if EDID is missing or differs. A dash (—) indicates an unavailable reading. Web and practice sessions show only relevant rows.

On native connections, Session Settings controls rotation, scaling, streaming, EDID and HDMI OUT privacy. Restore switches Original Pixel to Adaptive if the desktop would otherwise remain cropped.

- More → Device & Media includes WebRTC audio, microphone, Mouse Mode, Wake-on-LAN, power controls and virtual media. Under More → Device & Media → Mouse Mode, firmware that supports it can switch between Absolute Mouse (sends coordinates) and Relative Mouse (sends movement deltas); both use the device's USB mouse output independently of the local touch mode (Trackpad or Direct Touch). Availability depends on hardware and firmware. Direct H.264 carries video only. Camera forwarding requires firmware support. Select FEC in the official web console.
- Show Full Webpage is available only in WebKit. The remote computer receives US keyboard codes. For Chinese input, enable Pinyin on the computer, type with the English keyboard on your phone and select candidates on the computer.

## Build and license

Install Xcode and XcodeGen on macOS, run `xcodegen generate`, then sign with your own Team, Bundle ID and provisioning profile. The [build workflow](.github/workflows/ipa.yml) produces an unsigned IPA and a SHA-256 checksum. When re-signing, sign the embedded `Frameworks/WebRTC.framework` as well.

This project is independent of GL.iNet and the WebRTC project. It uses the [Noncommercial Source-Sharing License 1.0](LICENSE). Third-party terms apply separately. See the [WebRTC notices](App/Resources/WebRTC-LICENSE.txt).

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
| Switch touch modes | Direct Touch is the default: tap targets directly with no synthetic client arrow. Use More to switch to Trackpad; the pointer arrow appears only in Trackpad or while the virtual mouse is open. Turn external keyboard and mouse on or off under More → Touch Settings; touch input keeps working alongside the physical keyboard and mouse. |
| Use the virtual mouse | It starts docked; tap the mouse at the top right for the compact translucent controller, which shows the trackpad and pointer arrow and restores the previous Direct Touch or Trackpad mode when you tap × to dock it. Tap the arrow to expand L/R and the wheel. The lock and mouse buttons can be dragged independently; on release they snap back to the right edge without overlapping, for the current session. |
| Lock the display | The padlock shows the current state. Locking freezes local zoom and pan, hides Restore, and enables direct touch and Windows gestures. Pinching sends Ctrl + wheel to the remote app. |
| Enter text and shortcuts | Swipe left on PC for function keys and right to return. Scroll Shortcuts for Task Manager, Run, File Explorer and Find. Select System for the iOS keyboard. |
| Capture the desktop | On a native session, open More → Screenshot. Zoom, retake or share the full source frame, including areas outside your zoomed view. On devices with Live Text, select text or copy the entire transcript. |
| Adjust streaming | In Session Settings choose a supported streaming preset or target frame rate. Review the settings before applying. Presets preserve resolution and EDID. |

The translucent toolbar stays at the bottom right until you collapse it with ×. Tap Wi-Fi for Connection Status. Native sessions show HDMI, mouse, keyboard, audio, video format, EDID, bitrate, frame rate, packet loss, latency and transport. Frame dimensions appear separately if EDID is missing or differs. A dash (—) indicates an unavailable reading. Web and practice sessions show only relevant rows.

On native connections, Session Settings controls rotation, scaling, streaming, EDID and HDMI OUT privacy. Restore switches Original Pixel to Adaptive if the desktop would otherwise remain cropped.

- More → Device & Media includes WebRTC audio, microphone, Mouse Mode, Wake-on-LAN, power controls and virtual media. Under More → Device & Media → Mouse Mode, firmware that supports it can switch between Absolute Mouse (sends coordinates) and Relative Mouse (sends movement deltas); both use the device's USB mouse output independently of the local touch mode (Trackpad or Direct Touch). Availability depends on hardware and firmware. Direct H.264 carries video only. Camera forwarding requires firmware support. Select FEC in the official web console.
- Show Full Webpage is available only in WebKit. The remote computer receives US keyboard codes. For Chinese input, enable Pinyin on the computer, type with the English keyboard on your phone and select candidates on the computer.

## Build and license

Install Xcode and XcodeGen on macOS, run `xcodegen generate`, then sign with your own Team, Bundle ID and provisioning profile. The [build workflow](.github/workflows/ipa.yml) produces an unsigned IPA and a SHA-256 checksum. When re-signing, sign the embedded `Frameworks/WebRTC.framework` as well.

This project is independent of GL.iNet and the WebRTC project. It uses the [Noncommercial Source-Sharing License 1.0](LICENSE). Third-party terms apply separately. See the [WebRTC notices](App/Resources/WebRTC-LICENSE.txt).

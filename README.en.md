# GLKVM Touch

**English** · [简体中文](README.md)

![UI design preview: connection, quick bar, and More actions](docs/preview.png)

*UI design preview · Connection, quick bar, and More actions (design illustration, not screenshots)*

GLKVM Touch is an unofficial iOS 16+ touch client for controlling a GLKVM device's remote desktop from an iPhone or iPad.

## Features

- **Cloud and local access**: sign in to a China cloud account and pick a device, connect directly over HTTPS on the same network (IP / `.local`), or use fully offline practice mode.
- **Three viewing options**: native video is the default for local and device-relay connections; the admin password sheet offers Automatic / Direct H.264 / WebRTC / WebKit. Automatic tries H.264 first and falls back to WebRTC exactly once; WebKit full webpage remains an explicit fallback.
- **Desktop controls**: a transparent relative trackpad and direct touch share tap, double-tap, right-click, drag, scroll, pinch, and pan gestures; tap the mouse icon to open the virtual mouse and × to dock it. Drag the lock and mouse buttons independently for the current session.
- **Optional locked display**: freezes local zoom/pan and switches to absolute touch with Windows gestures (Win+Tab, Win+D, Win+Ctrl+arrows, Ctrl+wheel zoom); tap the padlock to toggle it. The icon shows the current state.
- **Session settings** let you rotate the native desktop and select Adaptive, Best Picture Quality or Original Pixel. Open Session Settings from the floating toolbar to adjust the stream, EDID or HDMI OUT screen privacy on supported devices. Device changes require confirmation and are checked by reading the settings back.
- **Appearance and help**: System / Light / Dark appearance is available at the top of the Home Settings tab and in session; includes gesture help cards, on-screen keyboard, long-press loupe, and sanitized diagnostics.
- **Remote keyboard** provides press highlights and haptics. Swipe left on PC for function keys and right to return, or tap a page indicator. The other tabs offer shortcuts and the built-in iPhone or iPad keyboard. The remote receives US keyboard codes. For Chinese, enable Pinyin on the computer, type on the phone's English keyboard and choose candidates on the computer.
- **Connection Status** on the floating toolbar shows the active transport, first frame, and input route. Logs exclude passwords, tokens, and URLs.

## Quick start

1. On Home choose Cloud to sign in and pick a device, or Local to enter the device's HTTPS address.
2. Open the device and enter the device admin password (user `admin`); optionally enable Remember Password to store it in the local Keychain, or choose WebKit to open the webpage directly.
3. The lower-right toolbar stays open until you tap ×. Tap the hand to switch between trackpad and direct touch. Enable external input in More actions → Touch Settings.
4. Building from source requires macOS, Xcode (iOS 16+ SDK), and XcodeGen: run `xcodegen generate`, then sign with your own Team, Bundle ID, and provisioning profile. The repository's unsigned [build workflow](.github/workflows/ipa.yml) produces the unsigned IPA and checksum; when re-signing, also sign the embedded `Frameworks/WebRTC.framework`.

## Notes and license

- This project is independent of GL.iNet and the WebRTC project; available features depend on device firmware support. Direct H.264 is video-only. Device & Media includes optional WebRTC audio, microphone, USB mouse settings, power controls and virtual media. Camera forwarding depends on firmware. Choose the vendor FEC mode in the full web console.
- Licensed under the [Noncommercial Source-Sharing License 1.0](LICENSE); third-party components and WebRTC keep their own terms. See [App/Resources/WebRTC-LICENSE.txt](App/Resources/WebRTC-LICENSE.txt) for the WebRTC notice.
- See [Technical details](docs/details.en.md) for full protocol constraints, build, and test notes; the UI preview image is a design illustration only.

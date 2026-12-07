# DroidMirror: Mirror and Control Your Android Phone on a Mac

<img src="docs/icon.png" width="112" alt="DroidMirror app icon: a phone with the Android robot on a grey tile">

**DroidMirror is a free, open-source macOS app that mirrors your Android phone's screen to your Mac and lets
you control it with your mouse, trackpad and keyboard, over Wi-Fi or USB.** It is an iPhone Mirroring
alternative for Android phones and a native scrcpy GUI for Mac: a phone-shaped window, QR-code pairing,
phone audio, clipboard sync and automatic reconnects. No root, and nothing to install on the phone.

[Website](https://mhdibrahimcn.github.io/droidmirror/) ·
[Install](#download-and-install) ·
[How to connect](#how-to-mirror-an-android-phone-to-a-mac) ·
[Shortcuts](#keyboard-shortcuts) ·
[FAQ](#faq)

<img src="docs/og.png" width="720" alt="DroidMirror: your Android phone, on your Mac">

<img src="docs/setup-code.png" width="240" alt="DroidMirror setup screen: pair an Android phone with a pairing code"> <img src="docs/mirroring.png" width="240" alt="DroidMirror window with the emulator-style side toolbar and the click-to-wake card">

| | |
|---|---|
| **Mac** | macOS 14 Sonoma or later, Intel or Apple silicon |
| **Phone** | Android 5+ with Developer options (Android 11+ for wireless pairing and audio) |
| **Connect** | QR code, pairing code, IP address, or USB (switches to Wi-Fi automatically) |
| **Price** | Free, Apache-2.0 |

## Features

- **Wireless Android screen mirroring on macOS**: live, hardware-accelerated H.264 at up to 60 fps.
- **Full control**: click to tap, drag to swipe, two-finger scroll, pinch to zoom, type with your Mac keyboard.
- **Three ways to connect**: scan a QR code (Android 11+), enter a pairing code, or plug in a USB cable.
- **USB to Wi-Fi, automatically**: plug in once and DroidMirror moves the phone to Wi-Fi, so you can unplug.
- **Phone audio on your Mac**: sound plays through the Mac's speakers or headphones (Android 11+).
- **Clipboard sync**: copy on the phone, paste on the Mac, and back (⌘C / ⌘V).
- **Drag and drop**: drop an APK to install it; drop any other file to send it to the phone's Downloads.
- **Caffeine mode**: keeps both the phone and the Mac awake while mirroring; restores the phone's timeout after.
- **Click to wake**: an asleep or locked phone wakes with one click; type the PIN on your keyboard.
- **Emulator-style side toolbar**: power, volume, rotate, screenshot, back, home, recents, notifications.
- **Native and light**: SwiftUI + AppKit, about 36 MB of memory, a few % CPU on a 2018 Intel MacBook Pro.

## Download and install

Build from source (a signed download is planned):

```bash
brew install scrcpy            # provides scrcpy-server 4.1, bundled into the app
git clone https://github.com/mhdibrahimcn/droidmirror.git
cd droidmirror
./scripts/bundle.sh            # → build/DroidMirror.app (bundles adb, the server and the icon)
cp -R build/DroidMirror.app /Applications/
```

Requirements: macOS 14 Sonoma or later (Intel or Apple silicon), and an Android phone with Developer options.
Android 11+ for wireless pairing and audio; USB works on older phones.

## How to mirror an Android phone to a Mac

1. On the phone, turn on **Developer options** (Settings › About phone › tap *Build number* 7 times).
2. Open DroidMirror and click **Get Started**.
3. Choose one:
   - **QR Code**: Developer options › *Wireless debugging* › *Pair device with QR code*, then scan the code on the Mac.
   - **Code**: *Pair device with pairing code*, then type the IP:port and 6-digit code into DroidMirror.
   - **USB**: turn on *USB debugging*, plug in, tap *Allow*. DroidMirror switches it to Wi-Fi for you.
4. The phone appears in a window on your Mac. Next time, DroidMirror reconnects automatically.

## Keyboard shortcuts

| Mac | Phone |
|---|---|
| Click / drag | Tap / swipe |
| Two-finger scroll · pinch | Scroll · pinch zoom |
| Right click · Esc · ⌘[ | Back |
| ⌘1 · ⌘2 | Home · Recent apps |
| ⌘3 · ⌘4 | Notifications · Quick settings |
| ⌘C · ⌘X · ⌘V | Copy · Cut · Paste (synced clipboard) |
| ⌥⌘↑ · ⌥⌘↓ | Volume up · down |
| ⇧⌘K | Caffeine (keep awake) on/off |
| ⌘+ · ⌘- · ⌘0 | Window size |

## FAQ

### Is there an "iPhone Mirroring" for Android phones on Mac?
Yes. DroidMirror gives Android phones the same kind of experience on macOS: the phone appears in its own
window on your Mac and you use it with your mouse and keyboard, wirelessly.

### Can I mirror my Android phone to my Mac without a cable?
Yes. On Android 11 and later, pair once with a QR code or pairing code over Wi-Fi. On older phones, connect a
USB cable once; DroidMirror switches the connection to Wi-Fi so you can unplug it.

### Is DroidMirror free?
Yes. It is free and open source. It reuses the open-source scrcpy server (Apache-2.0) on the phone side.

### Do I need to root my phone or install an app on it?
No. DroidMirror uses Android's built-in debugging features (adb). Nothing is installed permanently; a small
server runs only while you are mirroring and is removed when the session ends.

### Does it play the phone's audio on the Mac?
Yes, on Android 11 and later. You can turn audio off in Settings.

### Is my screen sent over the internet?
No. Video, audio and input travel only between your phone and your Mac on your local network or USB cable.
DroidMirror has no accounts, servers or analytics.

### Why does the phone screen go dark while mirroring?
That is the optional "turn phone screen off" setting, which saves battery and keeps the phone private. The
phone keeps running and the Mac still shows everything. Turn it off in Settings.

### How is DroidMirror different from scrcpy?
scrcpy is an excellent command-line tool and DroidMirror uses its phone-side server. DroidMirror replaces the
desktop side with a native Mac app: QR and code pairing, automatic USB-to-Wi-Fi, reconnects, Caffeine, a
menu bar icon, settings and a Mac-style window.

### Which Android phones work?
Any Android phone or tablet running Android 5 or later with Developer options enabled (Samsung, Pixel, Xiaomi,
POCO, OnePlus, Motorola and others). Wireless pairing and audio need Android 11 or later.

### Does it work on Apple silicon and Intel Macs?
Yes, on macOS 14 Sonoma or later.

## How it works

- `MirrorSession` pushes the scrcpy 4.1 server to the phone, opens an `adb forward` tunnel and three
  sockets: video (H.264), audio (raw 48 kHz PCM) and control.
- `VideoRenderer` converts Annex-B into AVCC `CMSampleBuffer`s for `AVSampleBufferDisplayLayer`, which
  decodes in hardware (VideoToolbox).
- `Control` serialises touch, key, scroll and clipboard messages; `ScreenNSView` maps Mac input onto them.
- `Pairing` implements the Android 11+ QR handshake (`WIFI:T:ADB;S:…;P:…;;` → mDNS `_adb-tls-pairing` →
  `adb pair`).

The server version is pinned (`MirrorSession.serverVersion`) and must match the bundled `scrcpy-server`.

## Development

Test hooks, driven by environment variables:
`DM_SNAPSHOT=<dir>` writes the window to `<dir>/window.png` every 2 s; `DM_CMD=<file>` accepts commands
(`connect`, `home`, `recents`, `back`, `power`, `wake`, `tap x y`, `swipe x1 y1 x2 y2`, `text …`,
`disconnect`, `pair`, `setup qr|code|usb`); `DM_SHOW_CONTROLS=1` pins the hover controls.

## License and credits

DroidMirror is licensed under the [Apache License 2.0](LICENSE). It bundles the [scrcpy](https://github.com/Genymobile/scrcpy) server and Android `adb`, both
Apache-2.0. The Android robot is reproduced or modified from work created and shared by Google and used
according to terms described in the Creative Commons 3.0 Attribution License. See [NOTICE](NOTICE).
DroidMirror is not affiliated with Google or Apple. Android is a trademark of Google LLC; iPhone and Mac are
trademarks of Apple Inc.

# DroidMirror

<img src="docs/icon.png" width="128" alt="DroidMirror icon">

<img src="docs/mirroring.png" width="260" alt="Mirroring window with side controls"> <img src="docs/setup-code.png" width="260" alt="Setup: pairing code">

Native macOS app (SwiftUI + AppKit) that mirrors and controls an Android phone over Wi-Fi, styled after the
phone-mirroring experience on macOS: a phone-shaped window, a title bar that appears on hover, QR pairing,
and auto-connect.

## Build

```bash
brew install scrcpy            # provides scrcpy-server 4.1 (bundled into the app)
./scripts/bundle.sh            # → build/DroidMirror.app (bundles adb + server + icon)
open build/DroidMirror.app
```

Requires macOS 14+, Android 11+ for wireless pairing and audio (USB works on older phones).

## Connect

Three ways, all in **Add Your Phone**:

- **QR code** (Android 11+): Developer options › Wireless debugging › *Pair device with QR code*, scan.
- **Pairing code**: *Pair device with pairing code*, type the IP:port + 6-digit code. Or connect straight
  to an already-paired phone / `adb tcpip` phone by IP.
- **USB**: turn on USB debugging, plug in, tap *Allow*. DroidMirror switches the phone to Wi-Fi automatically
  (`adb tcpip`, any Android version) so you can unplug. Pull the cable mid-session and it carries on over
  Wi-Fi.

The last phone reconnects automatically at launch, and dropped Wi-Fi sessions retry on their own.

## While mirroring

- Hover the phone: the title bar (Home, Recent apps) and an emulator-style side toolbar appear:
  Caffeine, Power, Volume, Rotate, Screenshot (to Desktop), Back, Home, Recents, Notifications.
- **Caffeine** (on by default, ⇧⌘K): the phone never sleeps while mirrored and is woken automatically if it
  dozes. Its own screen timeout is restored when you disconnect.
- Asleep phone: the window shows a lock card; click to wake and type the PIN on your keyboard.

| Input on Mac | Phone |
|---|---|
| Click / drag | Tap / swipe |
| Two-finger scroll | Scroll |
| Pinch | Pinch zoom |
| Right click / Esc / ⌘[ | Back |
| ⌘1 / ⌘2 | Home / Recent apps |
| ⌘3 / ⌘4 | Notifications / Quick settings |
| ⌘C / ⌘X / ⌘V | Copy / Cut / Paste (clipboard synced both ways) |
| Typing | Text into the focused field |
| ⌘⌥↑ / ⌘⌥↓ | Volume |
| ⌘+ / ⌘- / ⌘0 | Window size |
| Drop files on the window | APKs install, other files go to Downloads |

Settings (⌘,): turn phone screen off while mirroring, play audio on Mac, auto-switch USB to Wi-Fi, quality.

## How it works

- `MirrorSession` pushes the scrcpy 4.1 server (Apache-2.0) to the phone, opens an `adb forward` tunnel and
  three sockets: video (H.264), audio (raw 48 kHz PCM) and control.
- `VideoRenderer` turns Annex-B into `CMSampleBuffer`s for `AVSampleBufferDisplayLayer`, which decodes on the
  hardware (VideoToolbox).
- `Control` serialises touch/key/scroll/clipboard messages; `ScreenNSView` maps Mac input onto them.
- `Pairing` implements the Android 11+ QR handshake (`WIFI:T:ADB;S:…;P:…;;` → mDNS `_adb-tls-pairing` →
  `adb pair`).

The server version is pinned (`MirrorSession.serverVersion`) and must match the bundled `scrcpy-server`.

## Test hooks

`DM_SNAPSHOT=<dir>` writes the window to `<dir>/window.png` every 2 s; `DM_CMD=<file>` accepts commands
(`connect`, `home`, `recents`, `back`, `power`, `wake`, `tap x y`, `swipe x1 y1 x2 y2`, `text …`,
`disconnect`, `pair`, `setup qr|code|usb`). `DM_SHOW_CONTROLS=1` pins the hover controls.

import AppKit

/// Test hooks, driven by environment variables (no effect in normal use):
///  DM_SNAPSHOT=/path/dir  → writes window.png every 2 s (own window, no screen-recording permission needed)
///  DM_PHASE=pairing       → opens the pairing screen at launch
///  DM_CMD=/path/file      → polls a file for commands: home, recents, back, tap x y, swipe x1 y1 x2 y2, text <s>, disconnect
@MainActor
enum DebugHooks {
    static func install(model: AppModel) {
        let env = ProcessInfo.processInfo.environment
        if env["DM_PHASE"] == "pairing" { model.beginPairing() }
        if let dir = env["DM_SNAPSHOT"] {
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                MainActor.assumeIsolated { snapshot(to: dir) }
            }
        }
        if let cmdFile = env["DM_CMD"] {
            Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard let s = try? String(contentsOfFile: cmdFile, encoding: .utf8), !s.isEmpty else { return }
                    try? "".write(toFile: cmdFile, atomically: true, encoding: .utf8)
                    for line in s.split(separator: "\n") { run(String(line), model: model, cmdPath: cmdFile) }
                }
            }
        }
    }

    private static func run(_ line: String, model: AppModel, cmdPath: String) {
        let p = line.split(separator: " ").map(String.init)
        NSLog("DM_CMD \(line) phase=\(model.phase)")
        guard let cmd = p.first else { return }
        let session = model.session
        let w = UInt16(session?.videoSize.width ?? 0), h = UInt16(session?.videoSize.height ?? 0)
        func i(_ k: Int) -> Int32 { Int32(p[k]) ?? 0 }
        switch cmd {
        case "home": model.home()
        case "recents": model.appSwitcher()
        case "back": model.back()
        case "power": model.power()
        case "dumpwin":
            var out = ""
            for w in NSApp.windows where w.isVisible {
                out += "WIN \(type(of: w)) opaque=\(w.isOpaque) bg=\(w.backgroundColor) shadow=\(w.hasShadow) frame=\(w.frame)\n"
                func walk(_ v: NSView, _ d: Int) {
                    let bg = v.layer?.backgroundColor.map { "\($0)" } ?? "-"
                    out += String(repeating: "  ", count: d) + "\(type(of: v)) opaque=\(v.isOpaque) hidden=\(v.isHidden) layerBG=\(bg) \(v.frame)\n"
                    v.subviews.forEach { walk($0, d + 1) }
                }
                if let root = w.contentView?.superview { walk(root, 0) }
            }
            try? out.write(toFile: cmdPath + ".out", atomically: true, encoding: .utf8)
        case "screenshot": model.screenshot()
        case "wake": model.wake()
        case "connect": if let d = model.devices.first { model.connect(d) }
        case "disconnect": model.disconnect()
        case "pair": model.beginPairing()
        case "setup" where p.count >= 2:
            let m: AppModel.SetupMethod = p[1] == "usb" ? .usb : p[1] == "code" ? .code : .qr
            model.beginPairing(m)
        case "text": session?.send(Control.text(p.dropFirst().joined(separator: " ")))
        case "tap" where p.count >= 3:
            session?.send(Control.touch(.down, pointer: 0, x: i(1), y: i(2), width: w, height: h, pressure: 1))
            session?.send(Control.touch(.up, pointer: 0, x: i(1), y: i(2), width: w, height: h, pressure: 0))
        case "swipe" where p.count >= 5:
            let steps: Int32 = 12
            session?.send(Control.touch(.down, pointer: 0, x: i(1), y: i(2), width: w, height: h, pressure: 1))
            for k in 1 ... steps {
                let x = i(1) + (i(3) - i(1)) * k / steps, y = i(2) + (i(4) - i(2)) * k / steps
                session?.send(Control.touch(.move, pointer: 0, x: x, y: y, width: w, height: h, pressure: 1))
            }
            session?.send(Control.touch(.up, pointer: 0, x: i(3), y: i(4), width: w, height: h, pressure: 0))
        case "scroll" where p.count >= 2:
            session?.send(Control.scroll(x: Int32(w / 2), y: Int32(h / 2), width: w, height: h, h: 0, v: Float(p[1]) ?? 0))
        default: break
        }
    }

    private static func snapshot(to dir: String) {
        guard let win = NSApp.windows.first(where: { $0.isVisible && $0.frame.height > 300 }) else { return }
        guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(win.windowNumber),
                                               [.bestResolution]) else { return } // includes the native shadow
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/window.png"))
    }
}


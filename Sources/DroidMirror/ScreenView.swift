import AppKit
import SwiftUI

/// Hosts the decoded video layer and turns mouse / trackpad / keyboard input into
/// Android touch, scroll and key events.
final class ScreenNSView: NSView {
    weak var model: AppModel?
    private var videoLayer: CALayer?
    private var touchDown = false

    var session: MirrorSession? {
        didSet {
            guard session !== oldValue else { return }
            videoLayer?.removeFromSuperlayer()
            if let l = session?.video.layer {
                layer?.addSublayer(l)
                videoLayer = l
                needsLayout = true
            }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer?.frame = bounds
        CATransaction.commit()
    }

    /// The frame currently shown, grabbed from our own window (instant; no screen-recording permission).
    func snapshotImage() -> NSImage? {
        guard let window, let screen = window.screen ?? NSScreen.screens.first else { return nil }
        let inWindow = convert(bounds, to: nil)
        let onScreen = window.convertToScreen(inWindow)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let cgRect = CGRect(x: onScreen.minX, y: primaryHeight - onScreen.maxY,
                            width: onScreen.width, height: onScreen.height)
        guard let cg = CGWindowListCreateImage(cgRect, .optionIncludingWindow, CGWindowID(window.windowNumber),
                                               [.boundsIgnoreFraming, .bestResolution]) else { return nil }
        return NSImage(cgImage: cg, size: bounds.size)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    // MARK: Touch

    private func devicePoint(_ event: NSEvent) -> (Int32, Int32, UInt16, UInt16)? {
        guard let session, session.videoSize.width > 0, bounds.width > 0 else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        let w = session.videoSize.width, h = session.videoSize.height
        let x = min(max(p.x / bounds.width, 0), 1) * w
        let y = min(max(p.y / bounds.height, 0), 1) * h
        return (Int32(x), Int32(y), UInt16(w), UInt16(h))
    }

    private func sendTouch(_ action: Control.MotionAction, _ event: NSEvent) {
        guard let (x, y, w, h) = devicePoint(event) else { return }
        session?.send(Control.touch(action, pointer: 0, x: x, y: y, width: w, height: h,
                                    pressure: action == .up ? 0 : 1))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if session?.isAsleep == true {
            session?.wake()
            return
        }
        touchDown = true
        sendTouch(.down, event)
    }

    override func mouseDragged(with event: NSEvent) {
        if touchDown { sendTouch(.move, event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard touchDown else { return }
        touchDown = false
        sendTouch(.up, event)
    }

    override func rightMouseDown(with event: NSEvent) { session?.press(Control.Key.back) }
    override func otherMouseDown(with event: NSEvent) { session?.press(Control.Key.home) }

    override func scrollWheel(with event: NSEvent) {
        guard let (x, y, w, h) = devicePoint(event) else { return }
        let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 / 14 : 1
        let hs = Float(event.scrollingDeltaX * k), vs = Float(event.scrollingDeltaY * k)
        guard hs != 0 || vs != 0 else { return }
        session?.send(Control.scroll(x: x, y: y, width: w, height: h, h: -hs, v: vs))
    }

    override func magnify(with event: NSEvent) {
        // Pinch on the trackpad → two-finger pinch around the cursor.
        guard let (x, y, w, h) = devicePoint(event) else { return }
        let phaseBegan = event.phase.contains(.began)
        let ended = event.phase.contains(.ended) || event.phase.contains(.cancelled)
        if phaseBegan { pinchSpread = 60 }
        pinchSpread = max(10, min(CGFloat(min(w, h)) / 2, pinchSpread * (1 + event.magnification)))
        let d = Int32(pinchSpread)
        let action: Control.MotionAction = phaseBegan ? .down : (ended ? .up : .move)
        session?.send(Control.touch(action, pointer: 1, x: x - d, y: y, width: w, height: h, pressure: ended ? 0 : 1))
        session?.send(Control.touch(action, pointer: 2, x: x + d, y: y, width: w, height: h, pressure: ended ? 0 : 1))
    }

    private var pinchSpread: CGFloat = 60

    // MARK: Keyboard

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.contains(.command), let s = session else {
            return super.performKeyEquivalent(with: event)
        }
        let ctrlOn: Int32 = 0x1000
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v": model?.syncClipboardToPhone(paste: true)
        case "c": model?.copyFromPhone()
        case "x": s.send(Control.getClipboard(copyKey: 2))
        case "a": s.press(29, meta: ctrlOn)
        case "z": s.press(54, meta: ctrlOn)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard let s = session else { return }
        if event.modifierFlags.contains(.command) { return }
        let map: [UInt16: Int32] = [
            36: Control.Key.enter, 76: Control.Key.enter, 51: Control.Key.del, 117: Control.Key.forwardDel,
            48: Control.Key.tab, 53: Control.Key.back,
            123: Control.Key.dpadLeft, 124: Control.Key.dpadRight,
            125: Control.Key.dpadDown, 126: Control.Key.dpadUp,
            115: Control.Key.moveHome, 119: Control.Key.moveEnd,
            116: Control.Key.pageUp, 121: Control.Key.pageDown,
        ]
        if let code = map[event.keyCode] {
            let shift: Int32 = event.modifierFlags.contains(.shift) ? 0x41 : 0
            s.send(Control.keycode(.down, code, repeat: event.isARepeat ? 1 : 0, meta: shift))
            s.send(Control.keycode(.up, code, meta: shift))
        } else if let chars = event.characters, !chars.isEmpty,
                  chars.unicodeScalars.allSatisfy({ $0.value >= 0x20 && !(0xF700 ... 0xF8FF).contains($0.value) }) {
            s.send(Control.text(chars))
        }
    }

    // MARK: Drag & drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        model?.handleDrop(urls)
        return true
    }
}

struct ScreenView: NSViewRepresentable {
    let model: AppModel
    let session: MirrorSession?

    func makeNSView(context: Context) -> ScreenNSView {
        let v = ScreenNSView()
        v.model = model
        model.screenView = v
        v.session = session
        return v
    }

    func updateNSView(_ v: ScreenNSView, context: Context) {
        v.model = model
        model.screenView = v
        v.session = session
    }
}

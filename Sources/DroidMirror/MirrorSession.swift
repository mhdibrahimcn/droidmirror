import AppKit
import Foundation

/// One live mirroring connection to a device: pushes the scrcpy server, opens the
/// video / audio / control sockets, and pumps them on background threads.
final class MirrorSession {
    struct Options {
        var maxSize = 1600
        var bitRate = 8_000_000
        var maxFPS = 60
        var audio = true
        var screenOff = true
        /// Caffeine: keep the phone from sleeping while mirroring.
        var keepAwake = true
    }

    static let neverSleepMs = Int(Int32.max)
    /// The phone's own screen timeout, read before we touch it. The server restores it on exit.
    private var originalTimeoutMs = 60_000
    private var scid = ""

    static let serverVersion = "4.1"
    private static let devicePath = "/data/local/tmp/droidmirror-server.jar"

    let serial: String
    let options: Options
    let video = VideoRenderer()
    let audio = AudioPlayer()

    // Callbacks, always delivered on the main queue.
    var onVideoSize: ((CGSize) -> Void)?
    var onDeviceName: ((String) -> Void)?
    var onClipboard: ((String) -> Void)?
    var onEnded: ((Error?) -> Void)?

    private(set) var videoSize: CGSize = .zero
    private let frameLock = NSLock()
    private var lastFrame = CFAbsoluteTimeGetCurrent()

    /// No video for a while. Only a hint: a still screen can pause the encoder for seconds, so
    /// confirm with `queryPower()` before treating the phone as asleep.
    var framesStalled: Bool {
        frameLock.withLock { CFAbsoluteTimeGetCurrent() - lastFrame > 1.2 }
    }

    struct PowerState {
        var asleep: Bool
        /// Why it last went to sleep: "timeout", "power_button", "sleep_button", …
        var sleepReason: String?
    }

    /// Asks the phone's power service whether it is asleep, and why. nil if it didn't answer.
    func queryPower() async -> PowerState? {
        // Full grep (no -m1): stopping early breaks dumpsys's pipe and adds an error line.
        let r = await ADB.run(["-s", serial, "shell", "dumpsys power | grep -E 'mWakefulness=|mLastSleepReason='"],
                              timeout: 5)
        func value(_ key: String) -> String? {
            for line in r.output.split(whereSeparator: \.isNewline) {
                guard let eq = line.firstIndex(of: "="), line[..<eq].hasSuffix(key) else { continue }
                let v = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if !v.isEmpty, Int(v) == nil { return v }   // skip the numeric proto copy
            }
            return nil
        }
        guard let state = value("mWakefulness") else { return nil }
        return PowerState(asleep: state == "Asleep" || state == "Dozing", sleepReason: value("mLastSleepReason"))
    }

    /// Toggles caffeine mid-session (the server still restores the original value on exit).
    func setKeepAwake(_ on: Bool) {
        let ms = on ? Self.neverSleepMs : originalTimeoutMs
        let serial = serial
        Task.detached { await ADB.run(["-s", serial, "shell", "settings", "put", "system", "screen_off_timeout", "\(ms)"]) }
    }

    /// Wakes the phone (shows its lock screen); re-blanks the physical panel if configured.
    func wake() {
        press(Control.Key.wakeup)
        if options.screenOff {
            // Blank the panel again as soon as it lights, and once more after the unlock animation.
            for delay in [0.35, 1.2] {
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.send(Control.setDisplayPower(false))
                }
            }
        }
    }
    private var server: Process?
    private var videoSocket: TCPSocket?
    private var audioSocket: TCPSocket?
    private var controlSocket: TCPSocket?
    private var port: UInt16 = 0
    private var stopped = false
    private let stateLock = NSLock()
    private let sendQueue = DispatchQueue(label: "droidmirror.control", qos: .userInteractive)

    init(serial: String, options: Options = Options()) {
        self.serial = serial
        self.options = options
    }

    // MARK: Lifecycle

    func start() async throws {
        guard let jar = Self.serverJar() else { throw MirrorError.serverMissing }

        let push = await ADB.run(["-s", serial, "push", jar, Self.devicePath], timeout: 30)
        guard push.ok else { throw MirrorError.pushFailed(push.output.trimmingCharacters(in: .whitespacesAndNewlines)) }

        // A server left over from a session that didn't end cleanly (app killed, Wi-Fi dropped while the
        // phone slept) still holds "never sleep". Stop it; its clean-up restores the real timeout.
        // Its `sh` wrapper ignores SIGTERM, so signal the server itself (the wrapper's child).
        _ = await ADB.run(["-s", serial, "shell",
                           "k=0; for p in $(pgrep -f '[d]roidmirror-server.jar'); do pkill -P $p && k=1; done; "
                           + "[ $k = 1 ] && sleep 0.8; true"], timeout: 8)

        let current = await ADB.run(["-s", serial, "shell", "settings", "get", "system", "screen_off_timeout"])
        let savedKey = "phoneScreenOffTimeoutMs"
        if let ms = Int(current.output.trimmingCharacters(in: .whitespacesAndNewlines)), ms > 0, ms < Self.neverSleepMs {
            originalTimeoutMs = ms
            UserDefaults.standard.set(ms, forKey: savedKey)
        } else {
            // Still "never" from an older build: put back the last real value so clean-up restores it.
            let saved = UserDefaults.standard.integer(forKey: savedKey)
            if saved > 0 { originalTimeoutMs = saved }
            _ = await ADB.run(["-s", serial, "shell", "settings", "put", "system", "screen_off_timeout",
                               "\(originalTimeoutMs)"])
        }

        // stop() may have been called while we waited (e.g. a second connect replaced this session).
        if stateLock.withLock({ stopped }) { throw CancellationError() }

        let scid = String(format: "%08x", UInt32.random(in: 0 ..< 0x7FFF_FFFF))
        let port = UInt16.random(in: 27200 ..< 27900)
        let fwd = await ADB.run(["-s", serial, "forward", "tcp:\(port)", "localabstract:scrcpy_\(scid)"])
        guard fwd.ok else { throw MirrorError.pushFailed(fwd.output) }

        var args = ["-s", serial, "shell", "CLASSPATH=\(Self.devicePath)", "app_process", "/",
                    "com.genymobile.scrcpy.Server", Self.serverVersion,
                    "scid=\(scid)", "log_level=info", "tunnel_forward=true",
                    "video_codec=h264", "max_size=\(options.maxSize)",
                    "video_bit_rate=\(options.bitRate)", "max_fps=\(options.maxFPS)",
                    "control=true", "clipboard_autosync=true", "stay_awake=true", "power_on=true",
                    "screen_off_timeout=\(options.keepAwake ? Self.neverSleepMs : originalTimeoutMs)"]
        if options.audio {
            args += ["audio=true", "audio_codec=raw"]
        } else {
            args += ["audio=false"]
        }
        // Launch under the lock so finish() either sees the server (and kills it) or stops us first;
        // a server started after stop() would hold "never sleep" with nobody to end it.
        let launched: Bool = try stateLock.withLock {
            guard !stopped else { return false }
            self.scid = scid
            self.port = port
            server = try ADB.spawn(args) { [weak self] _ in
                self?.finish(MirrorError.protocolError("The phone ended the session."))
            }
            return true
        }
        guard launched else {
            _ = await ADB.run(["-s", serial, "forward", "--remove", "tcp:\(port)"])
            throw CancellationError()
        }

        try await openSockets()
        startPumps()
        if options.screenOff {
            // Give the encoder a moment to start before blanking the panel.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.send(Control.setDisplayPower(false))
            }
        }
    }

    func stop() {
        finish(nil)
    }

    private func finish(_ error: Error?) {
        stateLock.lock()
        if stopped { stateLock.unlock(); return }
        stopped = true
        stateLock.unlock()

        if options.screenOff, let c = controlSocket {
            sendQueue.sync { _ = c.write(Control.setDisplayPower(true)) }
        }
        videoSocket?.close(); audioSocket?.close(); controlSocket?.close()
        server?.terminate()
        // Closing the sockets doesn't always end the server while the phone sleeps. Kill it so its
        // clean-up runs (restores the screen timeout and display power). A detached process, so
        // this still happens when the app is quitting.
        if let exe = ADB.executable, !scid.isEmpty {
            let kill = Process()
            kill.executableURL = URL(fileURLWithPath: exe)
            kill.arguments = ["-s", serial, "shell", "pkill -f '[s]cid=\(scid)'"]
            try? kill.run()
        }
        audio.stop()
        let serial = serial, port = port
        Task.detached { await ADB.run(["-s", serial, "forward", "--remove", "tcp:\(port)"]) }
        DispatchQueue.main.async { self.onEnded?(error) }
    }

    // MARK: Sockets

    private func openSockets() async throws {
        // With a forward tunnel, connect() succeeds even before the server listens;
        // the server's dummy byte tells us it is really there.
        let deadline = Date().addingTimeInterval(10)
        var first: TCPSocket?
        while Date() < deadline, !stopped {
            if let s = TCPSocket(port: port), let b = s.read(1), b.count == 1 {
                first = s
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard let video = first else { throw MirrorError.connectFailed }
        videoSocket = video
        if options.audio {
            guard let a = TCPSocket(port: port) else { throw MirrorError.connectFailed }
            audioSocket = a
        }
        guard let c = TCPSocket(port: port) else { throw MirrorError.connectFailed }
        controlSocket = c

        guard let meta = video.read(64) else { throw MirrorError.protocolError("missing device info") }
        let name = String(decoding: meta.prefix { $0 != 0 }, as: UTF8.self)
        DispatchQueue.main.async { self.onDeviceName?(name) }

        guard let codec = video.read(4), codec.u32(at: 0) == 0x6832_3634 else {
            throw MirrorError.protocolError("unexpected video codec")
        }
    }

    private func startPumps() {
        Thread.detachNewThread { [weak self] in self?.videoLoop() }
        if options.audio {
            audio.start()
            Thread.detachNewThread { [weak self] in self?.audioLoop() }
        }
        Thread.detachNewThread { [weak self] in self?.controlLoop() }
    }

    private func videoLoop() {
        Thread.current.qualityOfService = .userInteractive
        guard let s = videoSocket else { return }
        while let header = s.read(12) {
            let hi = header.u64(at: 0)
            if hi >> 63 == 1 {
                // Session packet: new capture size (rotation / resize).
                let size = CGSize(width: Int(header.u32(at: 4)), height: Int(header.u32(at: 8)))
                videoSize = size
                DispatchQueue.main.async { self.onVideoSize?(size) }
                continue
            }
            let len = Int(header.u32(at: 8))
            guard let payload = s.read(len) else { break }
            frameLock.withLock { lastFrame = CFAbsoluteTimeGetCurrent() }
            video.handle(packet: payload, isConfig: (hi >> 62) & 1 == 1, isKey: (hi >> 61) & 1 == 1)
        }
        finish(stopped ? nil : MirrorError.protocolError("Video stream closed."))
    }

    private func audioLoop() {
        guard let s = audioSocket, let codec = s.read(4) else { return }
        // 0 means the device couldn't capture audio (Android < 11, or disabled).
        guard codec.u32(at: 0) == 0x0072_6177 else { return }
        while let header = s.read(12) {
            let hi = header.u64(at: 0)
            let len = Int(header.u32(at: 8))
            guard let payload = s.read(len) else { break }
            if (hi >> 62) & 1 == 1 { continue }
            audio.handle(pcm: payload)
        }
    }

    private func controlLoop() {
        guard let s = controlSocket else { return }
        while let type = s.read(1)?.first {
            switch type {
            case 0: // clipboard
                guard let lenData = s.read(4), let text = s.read(Int(lenData.u32(at: 0))) else { return }
                let str = String(decoding: text, as: UTF8.self)
                DispatchQueue.main.async { self.onClipboard?(str) }
            case 1: // ack clipboard
                _ = s.read(8)
            case 2: // uhid output
                guard let head = s.read(4) else { return }
                let len = Int(head[head.startIndex + 2]) << 8 | Int(head[head.startIndex + 3])
                _ = s.read(len)
            default:
                return
            }
        }
    }

    // MARK: Input

    func send(_ message: Data) {
        guard let c = controlSocket else { return }
        sendQueue.async { c.write(message) }
    }

    func press(_ keycode: Int32, meta: Int32 = 0) {
        send(Control.keycode(.down, keycode, meta: meta))
        send(Control.keycode(.up, keycode, meta: meta))
    }

    // MARK: Helpers

    static func serverJar() -> String? {
        if let p = Bundle.main.path(forResource: "scrcpy-server", ofType: nil) { return p }
        let fallbacks = ["/usr/local/share/scrcpy/scrcpy-server", "/opt/homebrew/share/scrcpy/scrcpy-server"]
        return fallbacks.first { FileManager.default.fileExists(atPath: $0) }
    }
}

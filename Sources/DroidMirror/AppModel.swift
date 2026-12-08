import AppKit
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case welcome
        case pairing
        case connecting(String)
        case mirroring
        case failed(String)
    }

    @Published var phase: Phase = .welcome {
        didSet { if phase != oldValue { updateMacAwake() } }
    }
    @Published var devices: [ADB.Device] = []
    @Published var deviceName = "Android"
    @Published var videoSize = CGSize(width: 1080, height: 2400)
    @Published var pairingCode = PairingCode()
    @Published var pairingStatus = "Waiting for your phone…"
    @Published var setupMethod: SetupMethod = .qr
    @Published var busy = false
    @Published var phoneAsleep = false
    @Published var caffeine = UserDefaults.standard.object(forKey: "caffeine") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(caffeine, forKey: "caffeine")
            session?.setKeepAwake(caffeine)
            if caffeine, phoneAsleep { wake() }
            updateMacAwake()
        }
    }
    @Published var setupError: String?

    enum SetupMethod: String, CaseIterable, Identifiable {
        case qr = "QR Code", code = "Code", usb = "USB"
        var id: String { rawValue }
    }
    @Published var scale: CGFloat = UserDefaults.standard.object(forKey: "scale") as? CGFloat ?? 1 {
        didSet { UserDefaults.standard.set(scale, forKey: "scale") }
    }

    @AppStorage("screenOff") var screenOff = true
    @AppStorage("audio") var audioEnabled = true
    @AppStorage("quality") var quality = 1
    @AppStorage("autoWireless") var autoWireless = true // 0 data saver, 1 balanced, 2 sharp
    @AppStorage("lastSerial") private var lastSerial = ""

    private(set) var session: MirrorSession?
    private var pairingTask: Task<Void, Never>?
    private var discoveryTask: Task<Void, Never>?
    private var lastPasteboardCount = NSPasteboard.general.changeCount
    private var autoConnectTried = false
    private var reconnectAttempts = 0
    private var lastDevice: ADB.Device?
    private var wirelessTried = Set<String>()
    private var userSlept = false
    private var macActivity: NSObjectProtocol?

    /// Caffeine covers the Mac too: no display or idle sleep while a phone is being mirrored.
    private func updateMacAwake() {
        let want = caffeine && phase == .mirroring
        if want, macActivity == nil {
            macActivity = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .userInitiated],
                reason: "Mirroring \(deviceName) with Caffeine on")
        } else if !want, let a = macActivity {
            ProcessInfo.processInfo.endActivity(a)
            macActivity = nil
        }
    }
    private var lastAutoWake = Date.distantPast
    private var lastSleepCheck = Date.distantPast
    private var sleepCheckRunning = false

    /// Frames stopping is only a hint (a still screen pauses the encoder too), so the phone's power
    /// service decides. Waking an awake phone would flash its screen on and off.
    private func checkSleep() {
        guard phase == .mirroring, let s = session, s.framesStalled else {
            if phoneAsleep { phoneAsleep = false }
            return
        }
        guard !sleepCheckRunning, Date().timeIntervalSince(lastSleepCheck) > 2.5 else { return }
        sleepCheckRunning = true
        lastSleepCheck = Date()
        Task {
            let power = await s.queryPower()
            sleepCheckRunning = false
            guard session === s, phase == .mirroring else { return }
            let asleep = power?.asleep ?? false
            if asleep != phoneAsleep { phoneAsleep = asleep }
            guard asleep, caffeine, !userSlept else { return }
            // Caffeine = always on, but only against the idle timeout: a power-button press means off.
            guard power?.sleepReason == "timeout" || power?.sleepReason == "inattentive" else {
                userSlept = true
                return
            }
            // A locked phone's lock screen sleeps it after 10 s whatever the timeout is. If it dozed
            // off again right after we woke it, stop instead of flashing the screen on and off;
            // the "click to wake" card takes over.
            guard Date().timeIntervalSince(lastAutoWake) > 30 else {
                userSlept = true
                return
            }
            lastAutoWake = Date()
            s.wake()
        }
    }

    /// One row per phone. A phone can be visible as USB, IP:port and mDNS name at once;
    /// prefer ready > Wi-Fi > stable mDNS name (survives DHCP address changes).
    var phones: [ADB.Device] {
        func rank(_ d: ADB.Device) -> Int {
            (d.isReady ? 4 : 0) + (d.isWireless ? 2 : 0) + (d.serial.contains("_adb-tls-connect") ? 1 : 0)
        }
        var best: [String: ADB.Device] = [:]
        var order: [String] = []
        for d in devices {
            let key = d.isReady ? d.model : d.serial
            if let cur = best[key] {
                if rank(d) > rank(cur) { best[key] = d }
            } else {
                best[key] = d; order.append(key)
            }
        }
        return order.compactMap { best[$0] }
    }

    private func wirelessTwin(of d: ADB.Device) -> ADB.Device? {
        devices.first { $0.isWireless && $0.isReady && $0.model == d.model && $0.serial != d.serial }
    }

    /// Plugged-in phones are moved to Wi-Fi in the background (adb tcpip), so the cable can come out.
    private func autoSwitchUSBToWireless(_ list: [ADB.Device]) async {
        guard autoWireless, phase != .mirroring else { return }
        if case .connecting = phase { return }
        for d in list where d.isReady && !d.isWireless && !wirelessTried.contains(d.serial)
            && !list.contains(where: { $0.isWireless && $0.isReady && $0.model == d.model }) {
            wirelessTried.insert(d.serial)
            _ = try? await ADB.goWireless(d.serial)
        }
    }

    var adbAvailable: Bool { ADB.executable != nil }

    /// Point size of the phone screen in the window.
    var phoneSize: CGSize {
        let height = 720 * scale
        let aspect = phase == .mirroring && videoSize.height > 0 ? videoSize.width / videoSize.height : 0.46
        return CGSize(width: (height * aspect).rounded(), height: height)
    }

    init() {
        startDiscovery()
        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.checkSleep()
            }
        }
    }

    // MARK: Discovery

    func startDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // While mirroring nothing on screen needs the list; poll rarely and skip mDNS work.
                if self.phase == .mirroring {
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    if self.phase == .mirroring {
                        let list = await ADB.devices()
                        if list != self.devices { self.devices = list }
                        continue
                    }
                }
                await Pairing.reconnectKnown()
                let list = await ADB.devices()
                // Publishing an identical array still redraws every observer; only publish real changes.
                if list != self.devices { self.devices = list }
                await self.autoSwitchUSBToWireless(list)
                if !self.autoConnectTried, self.phase == .welcome,
                   let last = self.phones.first(where: { $0.isReady && ($0.serial == self.lastSerial || $0.model == self.lastSerial) }) {
                    self.autoConnectTried = true
                    self.connect(last)
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    // MARK: Pairing

    func beginPairing(_ method: SetupMethod? = nil) {
        if let method { setupMethod = method }
        setupError = nil
        phase = .pairing
        if setupMethod == .qr { startQRPairing() } else { pairingTask?.cancel() }
    }

    func startQRPairing() {
        pairingCode = PairingCode()
        pairingStatus = "Waiting for your phone…"
        pairingTask?.cancel()
        let code = pairingCode
        pairingTask = Task { [weak self] in
            do {
                let serial = try await Pairing.run(code) { msg in self?.pairingStatus = msg }
                guard let self else { return }
                let dev = await ADB.devices().first { $0.serial == serial } ?? ADB.Device(serial: serial, model: "Android")
                self.connect(dev)
            } catch is CancellationError {
            } catch {
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    /// "Pair device with pairing code" flow.
    func pairWithCode(address: String, code: String) {
        let address = address.trimmingCharacters(in: .whitespaces)
        let code = code.filter(\.isNumber)
        guard address.contains(":"), code.count == 6 else {
            setupError = "Enter the IP address & port and the 6-digit code shown on your phone."
            return
        }
        busy = true; setupError = nil
        pairingTask?.cancel()
        pairingTask = Task { [weak self] in
            do {
                let serial = try await Pairing.pair(address: address, code: code) { _ in }
                guard let self else { return }
                self.busy = false
                let dev = await ADB.devices().first { $0.serial == serial } ?? ADB.Device(serial: serial, model: "Android")
                self.connect(dev)
            } catch {
                self?.busy = false
                self?.setupError = error.localizedDescription
            }
        }
    }

    /// Direct connect to an already-paired phone or one in TCP mode (ip:5555).
    func connect(address: String) {
        var address = address.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty else { return }
        if !address.contains(":") { address += ":5555" }
        busy = true; setupError = nil
        Task {
            let ok = await ADB.connect(address)
            busy = false
            if ok, let d = await ADB.devices().first(where: { $0.serial == address && $0.isReady }) {
                connect(d)
            } else {
                setupError = "Couldn't reach \(address). Check the address and that the phone is on the same Wi-Fi."
            }
        }
    }

    /// USB → Wi-Fi without pairing (adb tcpip). Then the cable can be unplugged.
    func goWireless(_ device: ADB.Device) {
        busy = true; setupError = nil
        phase = .connecting(device.displayName)
        Task {
            do {
                let serial = try await ADB.goWireless(device.serial)
                busy = false
                connect(ADB.Device(serial: serial, model: device.model))
            } catch {
                busy = false
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancelPairing() {
        pairingTask?.cancel()
        phase = .welcome
    }

    // MARK: Session

    func connect(_ device: ADB.Device) {
        var device = device
        if autoWireless, !device.isWireless, let twin = wirelessTwin(of: device) { device = twin }
        session?.stop()
        deviceName = device.displayName
        phase = .connecting(device.displayName)
        lastSerial = device.model
        lastDevice = device
        userSlept = false
        lastAutoWake = Date()   // starting a session powers the screen on, which counts as a wake

        var opts = MirrorSession.Options()
        opts.audio = audioEnabled
        opts.screenOff = screenOff
        opts.keepAwake = caffeine
        switch quality {
        case 0: opts.maxSize = 1024; opts.bitRate = 3_000_000; opts.maxFPS = 30
        case 2: opts.maxSize = 0; opts.bitRate = 16_000_000; opts.maxFPS = 60
        default: opts.maxSize = 1600; opts.bitRate = 8_000_000; opts.maxFPS = 60
        }

        let s = MirrorSession(serial: device.serial, options: opts)
        session = s
        s.onDeviceName = { [weak self] in self?.deviceName = $0 }
        s.onVideoSize = { [weak self] size in
            guard let self, self.session === s else { return }
            self.videoSize = size
            self.reconnectAttempts = 0
            if self.phase != .mirroring { self.phase = .mirroring }
        }
        s.onClipboard = { [weak self] text in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
            self?.lastPasteboardCount = pb.changeCount
        }
        s.onEnded = { [weak self] error in
            guard let self, self.session === s else { return }
            self.session = nil
            if let error {
                if !device.isWireless, let twin = self.wirelessTwin(of: device) {
                    self.connect(twin)
                } else if device.isWireless, self.reconnectAttempts < 4 {
                    self.autoReconnect(device)
                } else {
                    self.phase = .failed(error.localizedDescription)
                }
            } else {
                self.phase = .welcome
            }
        }
        Task {
            do { try await s.start() } catch {
                guard self.session === s else { return }
                s.stop()
                self.session = nil
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Wi-Fi blips and phone sleep drop wireless adb; retry quietly before giving up.
    private func autoReconnect(_ device: ADB.Device) {
        reconnectAttempts += 1
        phase = .connecting(device.displayName)
        let attempt = reconnectAttempts
        Task {
            try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
            if device.serial.contains(":"), !device.serial.contains("_adb-tls") { await ADB.connect(device.serial) }
            await Pairing.reconnectKnown()
            let list = await ADB.devices()
            if let d = list.first(where: { $0.isReady && ($0.serial == device.serial || $0.model == device.model) }) {
                connect(d)
            } else if attempt < 4 {
                autoReconnect(device)
            } else {
                phase = .failed("Lost connection to \(device.displayName). Make sure it's on the same Wi-Fi and Wireless debugging is on.")
            }
        }
    }

    func disconnect() {
        autoConnectTried = true
        session?.stop()
        session = nil
        phase = .welcome
    }

    func reconnect() {
        reconnectAttempts = 0
        if let d = devices.first(where: { $0.isReady && $0.model == lastSerial }) ?? devices.first(where: \.isReady) {
            connect(d)
        } else {
            phase = .welcome
        }
    }

    // MARK: Actions

    func home() { session?.press(Control.Key.home) }
    func appSwitcher() { session?.press(Control.Key.appSwitch) }
    func back() { session?.press(Control.Key.back) }
    func notifications() { session?.send(Control.expandNotifications) }
    func quickSettings() { session?.send(Control.expandSettings) }
    func wake() {
        userSlept = false
        session?.wake()
    }

    func power() {
        if phoneAsleep {
            wake()
        } else {
            userSlept = true
            session?.press(Control.Key.power)
        }
    }
    func rotate() { session?.send(Control.rotate) }

    // MARK: Screenshots (macOS-style: shutter, flash, floating thumbnail)

    enum ScreenshotAction: String, CaseIterable {
        case copy, save, both
        var title: String {
            switch self {
            case .copy: "Copy to Clipboard"
            case .save: "Save to Desktop"
            case .both: "Copy and Save"
            }
        }
    }

    struct Screenshot: Identifiable, Equatable {
        var id = UUID()
        let url: URL          // temp file, named like the final Desktop file so drags look right
        let image: NSImage
        var savedURL: URL?
        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.savedURL == b.savedURL }
    }

    @AppStorage("screenshotAction") var screenshotActionRaw = ScreenshotAction.copy.rawValue
    var screenshotAction: ScreenshotAction {
        get { ScreenshotAction(rawValue: screenshotActionRaw) ?? .copy }
        set { screenshotActionRaw = newValue.rawValue; objectWillChange.send() }
    }
    @Published var screenshotPreview: Screenshot?
    @Published var flashCount = 0
    weak var screenView: ScreenNSView?

    /// Takes a screenshot. The clipboard always gets a copy unless the action is save-only.
    func screenshot(_ action: ScreenshotAction? = nil) {
        guard let serial = session?.serial else { return }
        let action = action ?? screenshotAction
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "\(deviceName) \(f.string(from: Date())).png"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DroidMirror Screenshots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(name)
        screenshotPreview = nil

        // 1. Instant: the frame already on screen (our own window, no permission needed).
        guard let quick = screenView?.snapshotImage(), let quickData = quick.pngData() else { return }
        try? quickData.write(to: tmp)
        NSSound(named: "Grab")?.play()
        flashCount += 1
        if action != .save { putOnClipboard(quick, png: quickData) }
        var shot = Screenshot(url: tmp, image: quick)
        if action != .copy { shot.savedURL = saveToDesktop(tmp, reveal: false) }
        screenshotPreview = shot
        let shotID = shot.id
        let clipboardCount = NSPasteboard.general.changeCount

        // 2. Upgrade to the phone's full-resolution PNG when it arrives (a few seconds over Wi-Fi).
        let full = dir.appendingPathComponent(".full-" + name)
        Task {
            guard await ADB.run(["-s", serial, "exec-out", "screencap", "-p"], toFile: full.path),
                  let data = try? Data(contentsOf: full), let image = NSImage(data: data) else { return }
            _ = try? FileManager.default.replaceItemAt(tmp, withItemAt: full)
            if action != .save, NSPasteboard.general.changeCount == clipboardCount {
                putOnClipboard(image, png: data)
            }
            if let saved = shot.savedURL { try? data.write(to: saved) }
            if screenshotPreview?.id == shotID {
                screenshotPreview = Screenshot(id: shotID, url: tmp, image: image, savedURL: screenshotPreview?.savedURL)
            }
        }
    }

    private func putOnClipboard(_ image: NSImage, png: Data) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([image])
        pb.setData(png, forType: .png)
        lastPasteboardCount = pb.changeCount // don't echo the image back to the phone
    }

    @discardableResult
    private func saveToDesktop(_ file: URL, reveal: Bool) -> URL? {
        let dest = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop").appendingPathComponent(file.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        guard (try? FileManager.default.copyItem(at: file, to: dest)) != nil else { return nil }
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([dest]) }
        return dest
    }

    func saveScreenshot() {
        guard var shot = screenshotPreview else { return }
        if shot.savedURL == nil { shot.savedURL = saveToDesktop(shot.url, reveal: true) }
        else if let u = shot.savedURL { NSWorkspace.shared.activateFileViewerSelecting([u]) }
        screenshotPreview = nil
    }

    func openScreenshot() {
        guard let shot = screenshotPreview else { return }
        let file = shot.savedURL ?? shot.url
        if let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            NSWorkspace.shared.open([file], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(file)
        }
        screenshotPreview = nil
    }

    func dismissScreenshot() { screenshotPreview = nil }

    func volume(up: Bool) { session?.press(up ? Control.Key.volumeUp : Control.Key.volumeDown) }

    /// Pushes the Mac clipboard to the phone when it changed (called on focus / ⌘V).
    func syncClipboardToPhone(paste: Bool) {
        let pb = NSPasteboard.general
        guard let session else { return }
        if paste || pb.changeCount != lastPasteboardCount, let text = pb.string(forType: .string) {
            lastPasteboardCount = pb.changeCount
            session.send(Control.setClipboard(text, paste: paste))
        }
    }

    func copyFromPhone() { session?.send(Control.getClipboard(copyKey: 1)) }

    /// Drag-and-drop: APKs get installed, everything else lands in Downloads.
    func handleDrop(_ urls: [URL]) {
        guard let serial = session?.serial else { return }
        Task {
            for url in urls {
                if url.pathExtension.lowercased() == "apk" {
                    await ADB.run(["-s", serial, "install", "-r", url.path], timeout: 300)
                } else {
                    let dest = "/sdcard/Download/" + url.lastPathComponent
                    await ADB.run(["-s", serial, "push", url.path, dest], timeout: 300)
                    await ADB.run(["-s", serial, "shell", "am", "broadcast", "-a",
                                   "android.intent.action.MEDIA_SCANNER_SCAN_FILE", "-d", "file://\(dest)"])
                }
            }
        }
    }
}

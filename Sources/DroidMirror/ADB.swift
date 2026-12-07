import Foundation

/// Thin async wrapper around the `adb` binary.
enum ADB {
    struct Result {
        let status: Int32
        let output: String
        var ok: Bool { status == 0 }
    }

    struct Device: Identifiable, Hashable {
        enum State: String { case ready, unauthorized, offline }
        let serial: String
        let model: String
        var state: State = .ready
        var id: String { serial }
        var isReady: Bool { state == .ready }
        var isWireless: Bool { serial.contains(":") || serial.contains("._adb-tls-connect") }
        var displayName: String {
            state == .unauthorized ? "Android phone" : model.replacingOccurrences(of: "_", with: " ")
        }
    }

    struct MDNSService: Hashable {
        let name: String
        let type: String
        let address: String
    }

    /// Bundled adb first, then the usual install locations.
    static let executable: String? = {
        var candidates: [String] = []
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("adb").path {
            candidates.append(bundled)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        candidates += [
            "\(home)/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
        ]
        if let sdk = ProcessInfo.processInfo.environment["ANDROID_HOME"] {
            candidates.append("\(sdk)/platform-tools/adb")
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    @discardableResult
    static func run(_ args: [String], timeout: TimeInterval = 20) async -> Result {
        guard let exe = executable else { return Result(status: -1, output: "adb not found") }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                do { try p.run() } catch {
                    cont.resume(returning: Result(status: -1, output: error.localizedDescription))
                    return
                }
                let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                timer.cancel()
                cont.resume(returning: Result(status: p.terminationStatus,
                                              output: String(decoding: data, as: UTF8.self)))
            }
        }
    }

    /// Runs adb and writes its stdout to a file (binary-safe, e.g. screencap).
    static func run(_ args: [String], toFile path: String) async -> Bool {
        guard let exe = executable else { return false }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                FileManager.default.createFile(atPath: path, contents: nil)
                guard let out = FileHandle(forWritingAtPath: path) else { cont.resume(returning: false); return }
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: false); return }
                p.waitUntilExit()
                try? out.close()
                cont.resume(returning: p.terminationStatus == 0)
            }
        }
    }

    /// Starts a long-running adb process (used for the scrcpy server).
    static func spawn(_ args: [String], onExit: @escaping (Int32) -> Void) throws -> Process {
        guard let exe = executable else { throw MirrorError.adbMissing }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            #if DEBUG
            FileHandle.standardError.write(d)
            #endif
        }
        p.terminationHandler = { onExit($0.terminationStatus) }
        try p.run()
        return p
    }

    static func devices() async -> [Device] {
        let r = await run(["devices", "-l"])
        return r.output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, line.first != "*", !line.hasPrefix("List of") else { return nil }
            let state: Device.State
            switch parts[1] {
            case "device": state = .ready
            case "unauthorized": state = .unauthorized
            case "offline": state = .offline
            default: return nil
            }
            let model = parts.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) } ?? String(parts[0])
            return Device(serial: String(parts[0]), model: model, state: state)
        }
    }

    @discardableResult
    static func connect(_ address: String) async -> Bool {
        let r = await run(["connect", address], timeout: 10)
        return r.output.contains("connected to")
    }

    /// Phone's Wi-Fi IPv4 address, read over an existing (usually USB) connection.
    static func wifiAddress(_ serial: String) async -> String? {
        let r = await run(["-s", serial, "shell", "ip", "-f", "inet", "addr", "show", "wlan0"])
        if let m = r.output.range(of: #"inet (\d+\.\d+\.\d+\.\d+)"#, options: .regularExpression) {
            return String(r.output[m].dropFirst(5))
        }
        let route = await run(["-s", serial, "shell", "ip", "route"])
        if let m = route.output.range(of: #"src (\d+\.\d+\.\d+\.\d+)"#, options: .regularExpression) {
            return String(route.output[m].dropFirst(4))
        }
        return nil
    }

    /// USB → Wi-Fi: restarts adbd in TCP mode on port 5555 and connects to it.
    /// Works on any Android version, no pairing needed. Returns the new serial.
    static func goWireless(_ serial: String) async throws -> String {
        guard let ip = await wifiAddress(serial) else {
            throw MirrorError.protocolError("Your phone isn't on Wi-Fi.")
        }
        await run(["-s", serial, "tcpip", "5555"])
        let address = "\(ip):5555"
        for _ in 0 ..< 10 {
            try await Task.sleep(nanoseconds: 700_000_000)
            if await connect(address), await devices().contains(where: { $0.serial == address && $0.isReady }) {
                return address
            }
        }
        throw MirrorError.connectFailed
    }

    static func mdnsServices() async -> [MDNSService] {
        let r = await run(["mdns", "services"], timeout: 5)
        return r.output.split(separator: "\n").compactMap { line in
            let parts = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard parts.count >= 3, parts[1].hasPrefix("_adb") else { return nil }
            return MDNSService(name: String(parts[0]), type: String(parts[1]), address: String(parts[2]))
        }
    }
}

enum MirrorError: LocalizedError {
    case adbMissing, serverMissing, pushFailed(String), connectFailed, protocolError(String)

    var errorDescription: String? {
        switch self {
        case .adbMissing: "Android platform tools (adb) were not found."
        case .serverMissing: "The mirroring server component is missing from the app bundle."
        case .pushFailed(let s): "Couldn't prepare the phone: \(s)"
        case .connectFailed: "The phone didn't respond. Make sure it's unlocked and on the same Wi-Fi network."
        case .protocolError(let s): "Connection error: \(s)"
        }
    }
}

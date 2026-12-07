import CoreImage
import CoreImage.CIFilterBuiltins
import AppKit

/// Android 11+ "Pair device with QR code" flow — the same handshake Android Studio uses.
/// The Mac shows `WIFI:T:ADB;S:<name>;P:<password>;;`. The phone scans it and advertises
/// `_adb-tls-pairing._tcp` under <name>; we find it via adb's mDNS and run `adb pair`.
struct PairingCode {
    let name: String
    let password: String

    init() {
        let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")
        name = "droidmirror-" + String((0 ..< 6).map { _ in alphabet.randomElement()! })
        password = String((0 ..< 10).map { _ in alphabet.randomElement()! })
    }

    var payload: String { "WIFI:T:ADB;S:\(name);P:\(password);;" }

    func image(size: CGFloat) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = size / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}

enum Pairing {
    /// Waits for the phone to scan `code`, pairs, then connects. Returns the adb serial.
    static func run(_ code: PairingCode, status: @escaping @MainActor (String) -> Void) async throws -> String {
        // 1. Wait for the phone's pairing service.
        var pairAddress: String?
        while pairAddress == nil {
            try Task.checkCancellation()
            pairAddress = await ADB.mdnsServices()
                .first { $0.type.hasPrefix("_adb-tls-pairing") && $0.name == code.name }?.address
            if pairAddress == nil { try await Task.sleep(nanoseconds: 700_000_000) }
        }
        guard let pairAddress else { throw CancellationError() }
        await status("Pairing…")
        return try await pair(address: pairAddress, code: code.password, status: status)
    }

    /// "Pair device with pairing code": the phone shows IP:port and a 6-digit code.
    static func pair(address pairAddress: String, code: String, status: @escaping @MainActor (String) -> Void) async throws -> String {
        let host = pairAddress.split(separator: ":").first.map(String.init) ?? ""
        let r = await ADB.run(["pair", pairAddress, code], timeout: 20)
        guard r.ok, r.output.contains("Successfully paired") else {
            throw MirrorError.protocolError(r.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        await status("Connecting…")

        // 2. adb auto-connects paired devices it sees via mDNS; help it along.
        for _ in 0 ..< 40 {
            try Task.checkCancellation()
            if let d = await ADB.devices().first(where: { $0.isReady && ($0.serial.hasPrefix(host + ":") || $0.serial.contains("adb-tls-connect")) }) {
                return d.serial
            }
            if let svc = await ADB.mdnsServices().first(where: { $0.type.hasPrefix("_adb-tls-connect") && $0.address.hasPrefix(host + ":") }) {
                await ADB.run(["connect", svc.address], timeout: 10)
            }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        throw MirrorError.connectFailed
    }

    /// Reconnects to any previously paired phone that is advertising on the network.
    static func reconnectKnown() async {
        let connected = Set(await ADB.devices().map(\.serial))
        for svc in await ADB.mdnsServices() where svc.type.hasPrefix("_adb-tls-connect") {
            if !connected.contains(svc.address) {
                await ADB.run(["connect", svc.address], timeout: 5)
            }
        }
    }
}

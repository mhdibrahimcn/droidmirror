import Foundation

/// Minimal blocking TCP socket to the local adb forward. Reads run on dedicated threads.
final class TCPSocket {
    private(set) var fd: Int32 = -1
    private let writeLock = NSLock()

    init?(port: UInt16) {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var one: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r != 0 { close(); return nil }
    }

    deinit { close() }

    func close() {
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
            fd = -1
        }
    }

    /// Reads exactly `count` bytes, or nil on EOF/error.
    func read(_ count: Int) -> Data? {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        var got = 0
        let ok = data.withUnsafeMutableBytes { (buf: UnsafeMutableRawBufferPointer) -> Bool in
            while got < count {
                let n = recv(fd, buf.baseAddress! + got, count - got, 0)
                if n <= 0 { return false }
                got += n
            }
            return true
        }
        return ok ? data : nil
    }

    @discardableResult
    func write(_ data: Data) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        return data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> Bool in
            var sent = 0
            while sent < data.count {
                let n = send(fd, buf.baseAddress! + sent, data.count - sent, 0)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }
}

extension Data {
    func u32(at o: Int) -> UInt32 {
        let b = [UInt8](self[startIndex + o ..< startIndex + o + 4])
        return UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
    }

    func u64(at o: Int) -> UInt64 { UInt64(u32(at: o)) << 32 | UInt64(u32(at: o + 4)) }

    mutating func append<T: FixedWidthInteger>(be value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

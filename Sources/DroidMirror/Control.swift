import Foundation

/// scrcpy 4.1 control messages (client → device). Layout mirrors ControlMessageReader.java.
enum Control {
    enum KeyAction: UInt8 { case down = 0, up = 1 }
    enum MotionAction: UInt8 { case down = 0, up = 1, move = 2 }

    // Android keycodes used by the UI.
    enum Key {
        static let home: Int32 = 3
        static let back: Int32 = 4
        static let dpadUp: Int32 = 19, dpadDown: Int32 = 20, dpadLeft: Int32 = 21, dpadRight: Int32 = 22
        static let power: Int32 = 26
        static let tab: Int32 = 61
        static let enter: Int32 = 66
        static let del: Int32 = 67
        static let pageUp: Int32 = 92, pageDown: Int32 = 93
        static let escape: Int32 = 111
        static let forwardDel: Int32 = 112
        static let moveHome: Int32 = 122, moveEnd: Int32 = 123
        static let volumeUp: Int32 = 24, volumeDown: Int32 = 25
        static let appSwitch: Int32 = 187
        static let wakeup: Int32 = 224
    }

    static func keycode(_ action: KeyAction, _ code: Int32, repeat r: Int32 = 0, meta: Int32 = 0) -> Data {
        var d = Data([0, action.rawValue])
        d.append(be: code); d.append(be: r); d.append(be: meta)
        return d
    }

    static func text(_ s: String) -> Data {
        let utf8 = Data(s.utf8.prefix(300))
        var d = Data([1])
        d.append(be: UInt32(utf8.count)); d.append(utf8)
        return d
    }

    static func touch(_ action: MotionAction, pointer: UInt64, x: Int32, y: Int32,
                      width: UInt16, height: UInt16, pressure: Float) -> Data {
        var d = Data([2, action.rawValue])
        d.append(be: pointer)
        d.append(be: x); d.append(be: y); d.append(be: width); d.append(be: height)
        let p = pressure >= 1 ? UInt16.max : UInt16(max(0, pressure) * 65536)
        d.append(be: p)
        d.append(be: UInt32(0)) // action button
        d.append(be: UInt32(0)) // buttons
        return d
    }

    /// `h`/`v` are in [-16, 16].
    static func scroll(x: Int32, y: Int32, width: UInt16, height: UInt16, h: Float, v: Float) -> Data {
        func fixed(_ f: Float) -> Int16 {
            let n = max(-1, min(1, f / 16))
            return n >= 1 ? Int16.max : Int16(n * 32768)
        }
        var d = Data([3])
        d.append(be: x); d.append(be: y); d.append(be: width); d.append(be: height)
        d.append(be: fixed(h)); d.append(be: fixed(v))
        d.append(be: UInt32(0))
        return d
    }

    static func backOrScreenOn(_ action: KeyAction) -> Data { Data([4, action.rawValue]) }

    /// copyKey: 0 none, 1 copy, 2 cut
    static func getClipboard(copyKey: UInt8 = 0) -> Data { Data([8, copyKey]) }

    static func setClipboard(_ s: String, sequence: UInt64 = 0, paste: Bool) -> Data {
        let utf8 = Data(s.utf8)
        var d = Data([9])
        d.append(be: sequence)
        d.append(paste ? 1 : 0)
        d.append(be: UInt32(utf8.count)); d.append(utf8)
        return d
    }

    static func setDisplayPower(_ on: Bool) -> Data { Data([10, on ? 1 : 0]) }
    static let expandNotifications = Data([5])
    static let expandSettings = Data([6])
    static let collapsePanels = Data([7])
    static let rotate = Data([11])
}

import AVFoundation
import CoreMedia

/// Turns the scrcpy H.264 Annex-B stream into CMSampleBuffers and feeds an
/// AVSampleBufferDisplayLayer, which decodes on the GPU (VideoToolbox).
final class VideoRenderer {
    let layer = AVSampleBufferDisplayLayer()
    private var format: CMVideoFormatDescription?
    private var sps: Data?
    private var pps: Data?

    init() {
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        var tb: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
                                        sourceClock: CMClockGetHostTimeClock(), timebaseOut: &tb)
        if let tb {
            CMTimebaseSetRate(tb, rate: 1)
            layer.controlTimebase = tb
        }
    }

    /// Called on the video read thread. Parameter sets are copied (rare); frame NAL units go
    /// straight from the socket buffer into one CMBlockBuffer (Annex-B start codes → AVCC lengths).
    func handle(packet: Data, isConfig: Bool, isKey: Bool) {
        packet.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var frames: [Range<Int>] = []
            var total = 0
            Self.forEachNAL(bytes) { r in
                switch bytes[r.lowerBound] & 0x1F {
                case 7:
                    if sps.map({ !$0.elementsEqual(bytes[r]) }) ?? true { sps = Data(bytes[r]); format = nil }
                case 8:
                    if pps.map({ !$0.elementsEqual(bytes[r]) }) ?? true { pps = Data(bytes[r]); format = nil }
                case 9: break // access unit delimiter
                default:
                    frames.append(r); total += 4 + r.count
                }
            }
            if format == nil { buildFormat() }
            guard !isConfig, total > 0, let format else { return }

            var block: CMBlockBuffer?
            guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                                                     blockLength: total, blockAllocator: kCFAllocatorDefault,
                                                     customBlockSource: nil, offsetToData: 0, dataLength: total,
                                                     flags: kCMBlockBufferAssureMemoryNowFlag,
                                                     blockBufferOut: &block) == noErr,
                  let block else { return }
            var dst: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil,
                                              totalLengthOut: nil, dataPointerOut: &dst) == noErr,
                  let dst else { return }
            var o = 0
            for r in frames {
                var len = UInt32(r.count).bigEndian
                memcpy(dst + o, &len, 4)
                memcpy(dst + o + 4, bytes.baseAddress! + r.lowerBound, r.count)
                o += 4 + r.count
            }
            guard let sample = makeSample(block, size: total, format: format, isKey: isKey) else { return }
            if layer.status == .failed { layer.flush() }
            layer.enqueue(sample)
        }
    }

    /// Calls `body` with the byte range of each NAL unit (start codes excluded). No allocation.
    static func forEachNAL(_ b: UnsafeBufferPointer<UInt8>, _ body: (Range<Int>) -> Void) {
        let n = b.count
        var i = 0
        var start = -1
        while i + 2 < n {
            if b[i] == 0, b[i + 1] == 0, b[i + 2] == 1 {
                if start >= 0 {
                    var end = i
                    if end > start, b[end - 1] == 0 { end -= 1 }
                    if end > start { body(start ..< end) }
                }
                i += 3
                start = i
            } else {
                i += 1
            }
        }
        if start >= 0, start < n { body(start ..< n) }
    }

    func reset() {
        sps = nil; pps = nil; format = nil
        layer.flushAndRemoveImage()
    }

    private func buildFormat() {
        guard let sps, let pps else { return }
        var desc: CMFormatDescription?
        sps.withUnsafeBytes { s in
            pps.withUnsafeBytes { p in
                let ptrs = [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
                let sizes = [sps.count, pps.count]
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2,
                    parameterSetPointers: ptrs, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &desc)
            }
        }
        format = desc
        layer.flush()
    }

    private func makeSample(_ block: CMBlockBuffer, size: Int, format: CMVideoFormatDescription, isKey: Bool) -> CMSampleBuffer? {
        let len = size
        var sample: CMSampleBuffer?
        var size = len
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block,
                                        formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 0, sampleTimingArray: nil,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size,
                                        sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            if !isKey {
                CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                     Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
        }
        return sample
    }
}

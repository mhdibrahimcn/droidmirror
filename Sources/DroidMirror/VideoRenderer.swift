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

    /// Called on the video read thread.
    func handle(packet: Data, isConfig: Bool, isKey: Bool) {
        var frameNALs: [Data] = []
        for nal in Self.splitAnnexB(packet) {
            guard let header = nal.first else { continue }
            switch header & 0x1F {
            case 7: if sps != nal { sps = nal; format = nil }
            case 8: if pps != nal { pps = nal; format = nil }
            case 9: continue // access unit delimiter
            default: frameNALs.append(nal)
            }
        }
        if format == nil { buildFormat() }
        guard !isConfig, !frameNALs.isEmpty, let format else { return }

        var avcc = Data()
        for nal in frameNALs {
            avcc.append(be: UInt32(nal.count))
            avcc.append(nal)
        }
        guard let sample = makeSample(avcc, format: format, isKey: isKey) else { return }
        if layer.status == .failed { layer.flush() }
        layer.enqueue(sample)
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

    private func makeSample(_ data: Data, format: CMVideoFormatDescription, isKey: Bool) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        let len = data.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                                                 blockLength: len, blockAllocator: kCFAllocatorDefault,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: len,
                                                 flags: 0, blockBufferOut: &block) == noErr,
              let block else { return nil }
        data.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                                                 offsetIntoDestination: 0, dataLength: len) }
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

    /// Splits an Annex-B byte stream on 00 00 01 / 00 00 00 01 start codes.
    static func splitAnnexB(_ data: Data) -> [Data] {
        var nals: [Data] = []
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let b = raw.bindMemory(to: UInt8.self)
            let n = b.count
            var i = 0
            var start = -1
            while i + 2 < n {
                if b[i] == 0, b[i + 1] == 0, b[i + 2] == 1 {
                    if start >= 0 {
                        var end = i
                        if end > start, b[end - 1] == 0 { end -= 1 }
                        if end > start { nals.append(Data(b[start ..< end])) }
                    }
                    i += 3
                    start = i
                } else {
                    i += 1
                }
            }
            if start >= 0, start < n { nals.append(Data(b[start ..< n])) }
        }
        return nals
    }
}

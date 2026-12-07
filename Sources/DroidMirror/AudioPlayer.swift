import AVFoundation

/// Plays raw 48 kHz stereo s16le PCM from the phone with a small jitter buffer.
final class AudioPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    private let lock = NSLock()
    private var pendingFrames = 0
    private var started = false
    /// Above this much queued audio we drop packets to stay in sync with video.
    private let maxPendingFrames = 48_000 / 5 // 200 ms

    var volume: Float {
        get { node.volume }
        set { node.volume = newValue }
    }

    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    func start() {
        guard !started else { return }
        do {
            try engine.start()
            node.play()
            started = true
        } catch {
            NSLog("DroidMirror audio start failed: \(error)")
        }
    }

    func stop() {
        node.stop()
        engine.stop()
        started = false
        lock.withLock { pendingFrames = 0 }
    }

    /// Called on the audio read thread.
    func handle(pcm: Data) {
        guard started else { return }
        let frames = pcm.count / 4
        guard frames > 0 else { return }
        let drop = lock.withLock { pendingFrames > maxPendingFrames }
        if drop { return }
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buf.frameLength = AVAudioFrameCount(frames)
        let l = buf.floatChannelData![0], r = buf.floatChannelData![1]
        pcm.withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            for i in 0 ..< frames {
                l[i] = Float(Int16(littleEndian: s[2 * i])) / 32768
                r[i] = Float(Int16(littleEndian: s[2 * i + 1])) / 32768
            }
        }
        lock.withLock { pendingFrames += frames }
        node.scheduleBuffer(buf) { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.pendingFrames -= frames }
        }
    }
}

import AVFoundation

/// Records the microphone into memory. Audio is never written to disk.
final class Recorder: @unchecked Sendable {
    static let sampleRate = 16_000.0

    /// Loudness from 0 to 1, for the bars in the pill.
    var onLevel: (@Sendable (Float) -> Void)?

    private let queue = DispatchQueue(label: "hush.recorder", qos: .userInteractive)
    private let lock = NSLock()
    private var samples: [Float] = []
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    func start() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                self.lock.withLock { self.samples = [] }
                c.resume(with: Result { try self.open() })
            }
        }
    }

    func stop() async -> [Float] {
        await withCheckedContinuation { c in
            queue.async {
                self.close()
                let samples = self.lock.withLock {
                    defer { self.samples = [] }
                    return self.samples
                }
                c.resume(returning: samples)
            }
        }
    }

    /// What was recorded since the last time, while recording goes on. For meetings, which are too long to keep.
    func take() -> [Float] {
        lock.withLock {
            defer { samples = [] }
            return samples
        }
    }

    private func open() throws {
        close()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noMicrophone }
        guard let resampler = Resampler(from: format) else { throw RecorderError.noMicrophone }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self, let (new, loudness) = resampler.convert(buffer) else { return }
            lock.withLock { self.samples += new }
            let decibels = 10 * log10(max(loudness, 1e-10))
            onLevel?(max(0, min(1, (decibels + 55) / 40)))
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
        // If headphones are plugged in or out mid-sentence, carry on with the new microphone.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.queue.async { if self?.engine != nil { try? self?.open() } }
        }
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// The loudest 50 ms in the clip. Near zero means nobody spoke or the microphone is muted.
    static func peakLoudness(_ samples: [Float]) -> Float {
        stride(from: 0, to: samples.count, by: 800).map { start -> Float in
            let window = samples[start..<min(start + 800, samples.count)]
            return sqrt(window.reduce(0) { $0 + $1 * $1 } / Float(window.count))
        }.max() ?? 0
    }
}

/// Turns sound in any format into the 16 kHz mono the speech model takes.
final class Resampler {
    private let mono: AVAudioFormat, target: AVAudioFormat, converter: AVAudioConverter

    init?(from format: AVAudioFormat) {
        guard
            let mono = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
            let target = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Recorder.sampleRate, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: mono, to: target)
        else { return nil }
        self.mono = mono
        self.target = target
        self.converter = converter
    }

    /// `loudness` is the average energy of the sound.
    func convert(_ buffer: AVAudioPCMBuffer) -> (samples: [Float], loudness: Float)? {
        let frames = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        guard frames > 0, let source = buffer.floatChannelData,
            let mixed = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength)
        else { return nil }
        mixed.frameLength = buffer.frameLength
        let out = mixed.floatChannelData![0]
        var energy: Float = 0
        for i in 0..<frames {
            var sum: Float = 0
            for c in 0..<channels { sum += buffer.format.isInterleaved ? source[0][i * channels + c] : source[c][i] }
            out[i] = sum / Float(channels)
            energy += out[i] * out[i]
        }

        let capacity = AVAudioFrameCount(Double(frames) * target.sampleRate / mono.sampleRate) + 32
        guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var fed = false
        converter.convert(to: converted, error: nil) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return mixed
        }
        let new = UnsafeBufferPointer(start: converted.floatChannelData![0], count: Int(converted.frameLength))
        return (Array(new), energy / Float(frames))
    }
}

enum RecorderError: LocalizedError {
    case noMicrophone
    var errorDescription: String? { "No microphone found" }
}

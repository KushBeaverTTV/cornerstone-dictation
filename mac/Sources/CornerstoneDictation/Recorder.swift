import AVFoundation
import DictationCore

/// The microphone as 16 kHz mono 16-bit PCM. Keeps the whole take and hands out each piece as it arrives.
final class Recorder {
    static let maxSeconds = 600
    private let engine = AVAudioEngine()
    private var pcm = Data()
    private let lock = NSLock()
    private var running = false

    /// `onLevel` gets loudness from 0 to 1, `onChunk` each new piece of audio, `onLimit` fires once at ten minutes. All off the main thread.
    func start(onLevel: @escaping (Float) -> Void, onChunk: @escaping (Data) -> Void, onLimit: @escaping () -> Void) throws {
        let input = engine.inputNode
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0,
              let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Live.rate), channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: from, to: to) else { throw NSError(domain: "Cornerstone", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found."]) }
        var limitHit = false
        input.installTap(onBus: 0, bufferSize: 2048, format: from) { [weak self] buffer, _ in
            guard let self else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Double(Live.rate) / from.sampleRate) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: capacity) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return buffer
            }
            guard out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }
            let n = Int(out.frameLength)
            var sum = 0.0
            for i in 0..<n { let v = Double(samples[i]) / 32768; sum += v * v }
            let data = Data(bytes: samples, count: n * 2)
            self.lock.lock()
            let full = self.pcm.count >= Recorder.maxSeconds * Live.rate * 2
            if !full { self.pcm.append(data) }
            self.lock.unlock()
            if full { if !limitHit { limitHit = true; onLimit() }; return }
            onLevel(Float(min(1, (sum / Double(n)).squareRoot() * 8)))
            onChunk(data)
        }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
        running = true
    }

    /// Stops and returns everything recorded.
    @discardableResult func stop() -> Data {
        if running { engine.inputNode.removeTap(onBus: 0); engine.stop(); running = false }
        lock.lock(); defer { lock.unlock() }
        return pcm
    }
}

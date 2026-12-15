import AVFoundation
import AudioToolbox
import CoreAudio
import DictationCore

struct AudioInputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

/// The microphone as 16 kHz mono 16-bit PCM. Keeps the whole take and hands out each piece as it arrives.
final class Recorder {
    static let maxSeconds = 600
    private let engine = AVAudioEngine()
    private var pcm = Data()
    private let lock = NSLock()
    private var running = false

    /// All audio input devices currently connected to the Mac.
    static func inputDevices() -> [AudioInputDevice] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { dev -> AudioInputDevice? in
            var streamAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(dev, &streamAddr, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            guard let uid = stringProperty(dev, kAudioDevicePropertyDeviceUID), !uid.isEmpty,
                  let name = stringProperty(dev, kAudioObjectPropertyName), !name.isEmpty else { return nil }
            return AudioInputDevice(id: dev, uid: uid, name: name)
        }
    }

    private static func stringProperty(_ dev: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &ref) == noErr else { return nil }
        return ref?.takeRetainedValue() as String?
    }

    /// `onLevel` gets loudness from 0 to 1, `onChunk` each new piece of audio, `onLimit` fires once at ten minutes. All off the main thread.
    func start(micUID: String = "", voiceIsolation: Bool = true, onLevel: @escaping (Float) -> Void, onChunk: @escaping (Data) -> Void, onLimit: @escaping () -> Void) throws {
        let input = engine.inputNode
        if !micUID.isEmpty, let match = Recorder.inputDevices().first(where: { $0.uid == micUID }), let au = input.audioUnit {
            var devID = match.id
            _ = AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &devID, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        // Hardware echo and background-noise suppression; ignored if the selected device does not support it.
        if voiceIsolation { try? input.setVoiceProcessingEnabled(true) }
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

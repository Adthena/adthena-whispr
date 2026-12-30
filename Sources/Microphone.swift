import AVFoundation
import Accelerate

struct Chunk: Sendable {
    let pcm: Data
    let rms: Float
    var duration: Double { Double(pcm.count) / 48_000 }
}

// The tap uses one converter for the whole utterance, preserving resampler state
// across hardware buffers. The WebSocket expects little-endian mono PCM16.
final class PCMEncoder {
    private let converter: AVAudioConverter
    private let format: AVAudioFormat
    init(input: AVAudioFormat) throws {
        guard input.sampleRate > 0, input.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000,
                                         channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: target)
        else { throw VoiceError("Choose a working microphone in Sound settings.") }
        self.converter = converter
        self.format = target
    }

    func encode(_ buffer: AVAudioPCMBuffer) throws -> Chunk? {
        let frames = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 128
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))
        else { throw VoiceError("Could not allocate an audio buffer.") }
        // convert() calls the input block synchronously on this tap thread.
        final class Input: @unchecked Sendable {
            var buffer: AVAudioPCMBuffer?
            init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        }
        let input = Input(buffer)
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            guard let next = input.buffer else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            input.buffer = nil
            inputStatus.pointee = .haveData
            return next
        }
        guard status != .error else { throw VoiceError("The microphone format changed. Try again.") }
        guard out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return nil }
        let count = Int(out.frameLength)
        var floats = [Float](repeating: 0, count: count)
        vDSP_vflt16(samples, 1, &floats, 1, vDSP_Length(count))
        var rms: Float = 0
        vDSP_rmsqv(floats, 1, &rms, vDSP_Length(count))
        return Chunk(pcm: Data(bytes: samples, count: count * 2), rms: rms / 32768)
    }
}

// Engine lifecycle calls are serialized off the UI thread. Only owned bytes leave the tap.
final class Microphone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "AdthenaWhispr.input", qos: .userInitiated)
    private var engine: AVAudioEngine?

    func start(_ deliver: @escaping @MainActor @Sendable (Result<Chunk, Error>) -> Void) {
        queue.async {
            do {
                let engine = AVAudioEngine()
                let node = engine.inputNode
                let format = node.outputFormat(forBus: 0)
                let encoder = try PCMEncoder(input: format)
                node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                    do {
                        if let chunk = try encoder.encode(buffer) {
                            DispatchQueue.main.async { deliver(.success(chunk)) }
                        }
                    } catch {
                        DispatchQueue.main.async { deliver(.failure(error)) }
                    }
                }
                self.engine = engine
                engine.prepare()
                try engine.start()
            } catch {
                self.teardown()
                DispatchQueue.main.async { deliver(.failure(error)) }
            }
        }
    }

    private func teardown() {
        guard let engine else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
    }

    func stop(then completion: @escaping @MainActor @Sendable () -> Void = {}) {
        queue.async {
            self.teardown()
            DispatchQueue.main.async { completion() }
        }
    }
}

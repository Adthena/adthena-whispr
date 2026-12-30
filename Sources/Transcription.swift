import Foundation

enum Wire {
    static let url = URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!
    static func update(_ options: ListeningOptions = .init()) throws -> String {
        let input: [String: Any] = [
            "format": ["type": "audio/pcm", "rate": 24000],
            "transcription": options.transcription,
            "turn_detection": NSNull()
        ]
        let message: [String: Any] = ["type": "session.update",
                                      "session": ["type": "transcription", "audio": ["input": input]]]
        return String(decoding: try JSONSerialization.data(withJSONObject: message, options: .sortedKeys), as: UTF8.self)
    }
    static let commit = #"{"type":"input_audio_buffer.commit"}"#
    static func append(_ bytes: Data) -> String {
        #"{"type":"input_audio_buffer.append","audio":""# + bytes.base64EncodedString() + #""}"#
    }

    struct ServiceError: Decodable, Error {
        var code: String?
        var type: String?
        var explanation: VoiceError? {
            let labels = [code, type].compactMap { $0 }.joined(separator: " ").lowercased()
            if labels.contains("quota") || labels.contains("billing") {
                return VoiceError("OpenAI quota reached. Check your API billing.")
            }
            if labels.contains("auth") || labels.contains("api_key") {
                return VoiceError("OpenAI rejected the key. Replace it in Setup.")
            }
            if labels.contains("rate_limit") {
                return VoiceError("OpenAI is busy. Wait a moment and retry.")
            }
            return nil
        }
    }

    struct Event: Decodable {
        let type: String
        var delta: String?
        var transcript: String?
        var error: ServiceError?
        var usage: Usage?

        struct Usage: Decodable {
            let type: String?
            let seconds: Double?
        }
    }
}

protocol SpeechSocket: Sendable {
    func write(_ text: String) async throws
    func read() async throws -> Wire.Event
    func close()
}

struct OpenAISocket: SpeechSocket {
    private let socket: URLSessionWebSocketTask

    init(key: String, session: URLSession) {
        var request = URLRequest(url: Wire.url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        socket = session.webSocketTask(with: request)
        socket.resume()
    }

    func write(_ text: String) async throws {
        try await socket.send(.string(text))
    }

    func read() async throws -> Wire.Event {
        let data: Data
        switch try await socket.receive() {
        case .data(let payload): data = payload
        case .string(let text): data = Data(text.utf8)
        @unknown default: throw URLError(.cannotParseResponse)
        }
        return try JSONDecoder().decode(Wire.Event.self, from: data)
    }

    func close() { socket.cancel(with: .goingAway, reason: nil) }
}

// The send loop and the menu run on different executors. Only count successful
// writes, including audio sent before cancellation or a connection failure.
final class SentAudio: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = 0
    private var reported: Double?

    func wrote(_ count: Int) { lock.withLock { bytes += count } }

    func reconcile(_ usage: Wire.Event.Usage?) {
        guard let usage, usage.type == "duration", let seconds = usage.seconds,
              seconds.isFinite, seconds >= 0 else { return }
        lock.withLock { reported = seconds }
    }

    var seconds: Double {
        lock.withLock { reported ?? Double(bytes) / 48_000 }
    }
}

enum LiveStream {
    // Returns false if OpenAI refused the user's options and the session uses the defaults.
    @discardableResult
    static func configure(_ socket: any SpeechSocket, options: ListeningOptions = .init()) async throws -> Bool {
        var accepted = true
        let timer = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { socket.close() }
        }
        defer { timer.cancel() }
        while !Task.isCancelled {
            let event = try await socket.read()
            switch event.type {
            case "session.created": try await socket.write(Wire.update(options))
            case "session.updated": return accepted
            case "error":
                // A bad hint must not cost the user their dictation. Retry once without any.
                if accepted, options != .init(), event.error?.explanation == nil {
                    accepted = false
                    try await socket.write(Wire.update())
                    continue
                }
                throw event.error?.explanation ?? VoiceError("Live session refused. Check your API project’s model access.")
            default: continue
            }
        }
        throw CancellationError()
    }

    static func testConnection(key: String) async throws {
        let socket = OpenAISocket(key: key, session: Transcription.session)
        defer { socket.close() }
        try await configure(socket)
    }

    static func run(socket: any SpeechSocket, chunks: AsyncStream<Data>, audio: SentAudio = SentAudio(),
                    options: ListeningOptions = .init(), refused: @escaping @Sendable () async -> Void = {},
                    preview: @escaping @Sendable (String) async -> Void) async throws -> String {
        defer { socket.close() }
        // Only drain queued mic buffers after the server accepts the audio format.
        if try await !configure(socket, options: options) { await refused() }
        let sender = Task {
            do {
                for await data in chunks {
                    try Task.checkCancellation()
                    try await socket.write(Wire.append(data))
                    audio.wrote(data.count)
                }
                try Task.checkCancellation()
                try await socket.write(Wire.commit)
            } catch { socket.close() }
        }
        defer { sender.cancel() }
        var partial = ""
        while !Task.isCancelled {
            let event = try await socket.read()
            switch event.type {
            case "conversation.item.input_audio_transcription.delta":
                partial += event.delta ?? ""
                await preview(partial)
            case "conversation.item.input_audio_transcription.completed":
                audio.reconcile(event.usage)
                guard let text = event.transcript else { throw URLError(.cannotParseResponse) }
                return text
            case "error", "conversation.item.input_audio_transcription.failed":
                if let explanation = event.error?.explanation { throw explanation }
                throw VoiceError("OpenAI could not transcribe this session. Check live model access.")
            default: continue
            }
        }
        throw CancellationError()
    }
}

// Each press owns one live turn. Closing the socket unblocks a pending read.
@MainActor
final class Transcription {
    nonisolated static let session = URLSession(configuration: .ephemeral)
    let audio = SentAudio()
    private let socket: any SpeechSocket
    private let options: ListeningOptions
    private let chunks = AsyncStream<Data>.makeStream()
    private var liveTask: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var committed = false
    private var ended = false
    var preview: (String) -> Void = { _ in }
    var optionsRefused: () -> Void = {}
    var result: (Result<String, Error>) -> Void = { _ in }

    init(socket: any SpeechSocket, options: ListeningOptions = .init()) {
        self.socket = socket
        self.options = options
    }

    func start() {
        let update: @MainActor @Sendable (String) -> Void = { [weak self] text in
            guard let self, !ended, !committed else { return }
            preview(text)
        }
        let refused: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, !ended else { return }
            optionsRefused()
        }
        liveTask = Task { [weak self, socket, options, chunks, audio] in
            do {
                let text = try await LiveStream.run(socket: socket, chunks: chunks.stream, audio: audio,
                                                    options: options, refused: refused, preview: update)
                guard let self, !ended else { return }
                guard committed else { throw URLError(.badServerResponse) }
                complete(.success(text))
            } catch {
                self?.complete(.failure(error))
            }
        }
    }

    func append(_ bytes: Data) {
        guard !ended, !committed else { return }
        chunks.continuation.yield(bytes)
    }

    func finish() {
        guard !ended, !committed else { return }
        committed = true
        chunks.continuation.finish()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { self?.complete(.failure(URLError(.timedOut))) }
        }
    }

    private func complete(_ value: Result<String, Error>) {
        guard !ended else { return }
        cancel()
        result(value)
    }

    func cancel() {
        ended = true
        liveTask?.cancel()
        timeout?.cancel()
        chunks.continuation.finish()
        socket.close()
    }
}

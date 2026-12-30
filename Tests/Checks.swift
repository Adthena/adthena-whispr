import AVFoundation
import Foundation

private func expect(_ condition: Bool, _ message: String) {
    guard condition else { fatalError("Failed: \(message)") }
    print("PASS  \(message)")
}

// Only compiled into the test executable. Reads responses in protocol order,
// and emits a final response only after observing the client's commit.
private actor ScriptedSocket: SpeechSocket {
    let serviceError: Bool
    let refusesHints: Bool
    var writes: [String] = []
    var step = 0
    var preview = ""
    init(serviceError: Bool = false, refusesHints: Bool = false) {
        self.serviceError = serviceError
        self.refusesHints = refusesHints
    }
    func write(_ text: String) async throws { writes.append(text) }
    func read() async throws -> Wire.Event {
        step += 1
        switch step {
        case 1: return .init(type: "session.created")
        case 2:
            if serviceError {
                return .init(type: "error", error: .init(code: "invalid_api_key"))
            }
            if refusesHints, writes.last?.contains("prompt") == true {
                step -= 1
                return .init(type: "error", error: .init(code: "invalid_value", type: "invalid_request_error"))
            }
            return .init(type: "session.updated")
        case 3: return .init(type: "conversation.item.input_audio_transcription.delta", delta: "Hi")
        case 4: return .init(type: "conversation.item.input_audio_transcription.delta", delta: " there")
        default:
            for _ in 0..<100 {
                if writes.last == Wire.commit {
                    return .init(type: "conversation.item.input_audio_transcription.completed", transcript: "Hi there!")
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw URLError(.timedOut)
        }
    }
    func update(_ text: String) { preview = text }
    nonisolated func close() {}
}

// No user secrets or network calls are needed for setup lifecycle tests.
private final class TestVault: CredentialStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    private let inaccessible: Bool
    private let alreadyConfigured: Bool
    var prefersSavedKey: Bool { lock.withLock { value != nil || alreadyConfigured } }

    init(inaccessible: Bool = false, alreadyConfigured: Bool = false) {
        self.inaccessible = inaccessible
        self.alreadyConfigured = alreadyConfigured
    }

    func read() throws -> String? {
        if inaccessible { throw VoiceError("Locked") }
        return lock.withLock { value }
    }
    func save(_ key: String) throws {
        if inaccessible { throw VoiceError("Locked") }
        lock.withLock { value = key }
    }
    func remove() throws { lock.withLock { value = nil } }
}

private func checkCredentials() async throws {
    let vault = TestVault()
    let fresh = Credentials(storage: vault, environment: { nil })
    let first = "sk-" + String(repeating: "x", count: 30)
    let second = "sk-" + String(repeating: "y", count: 30)
    expect(try await fresh.load() == nil, "first launch without an environment file needs setup")
    expect((try? Credentials.validated(" ")) == nil &&
           (try? Credentials.validated("OPENAI_API_KEY=" + first)) == nil &&
           (try? Credentials.validated(first + "\r\nsecond")) == nil &&
           (try? Credentials.validated("sk-admin-" + first)) == nil, "reject malformed input and admin keys locally")
    let saved = try await fresh.testAndSave("  " + first + "\n") { candidate in
        expect(candidate == first, "trim the pasted key before testing")
    }
    expect(saved.source == .keychain && saved.key == first, "save approved project key")
    let afterRestart = Credentials(storage: vault, environment: { "existing" })
    expect(try await afterRestart.load()?.key == first, "saved key takes priority after restart")
    do {
        _ = try await afterRestart.testAndSave(second) { _ in throw VoiceError("Rejected") }
        fatalError("Invalid key unexpectedly saved")
    } catch {
        expect(try vault.read() == first, "failed replacement preserves the working key")
    }
    _ = try await afterRestart.testAndSave(second) { _ in }
    expect(try vault.read() == second, "replacement is persisted after verification")
    let restored = try await afterRestart.remove()
    expect(restored?.source == .environment && restored?.key == "existing", "removal reactivates existing developer configuration")
    expect(try await fresh.load() == nil, "removal leaves no key on a clean installation")
    let legacy = Credentials(storage: TestVault(inaccessible: true), environment: { "existing" })
    expect(try await legacy.load()?.source == .environment, "legacy configuration does not require keychain access")
    let locked = Credentials(storage: TestVault(inaccessible: true, alreadyConfigured: true), environment: { "existing" })
    do {
        _ = try await locked.load()
        fatalError("Locked keychain silently switched accounts")
    } catch { expect(true, "keychain errors do not switch accounts") }
    do {
        _ = try await locked.testAndSave(first) { _ in }
        fatalError("Storage failure reported success")
    } catch { expect(!error.localizedDescription.contains(first), "storage failure does not disclose the key") }
}

private func checkListening() async throws {
    func transcription(_ options: ListeningOptions) throws -> NSDictionary {
        let message = try JSONSerialization.jsonObject(with: Data(Wire.update(options).utf8)) as! NSDictionary
        return message.value(forKeyPath: "session.audio.input.transcription") as! NSDictionary
    }
    expect(try transcription(.init()) == ["model": "gpt-live-transcribe", "delay": "minimal"], "default options send no hints")
    var options = ListeningOptions()
    options.speed = .xhigh
    options.topics = [.email, .coding]
    options.context = " I say \"hello\".\n"
    options.words = "Adthena, Siobhan\n\n <b>Kai</b> \r\nAdthena,"
    options.language = "en"
    options.accent = .scottish
    let sent = try transcription(options)
    expect(sent["delay"] as? String == "xhigh" && sent["languages"] as? [String] == ["en"], "speed and language are sent")
    expect((sent["keywords"] as? [String])?.prefix(3) == ["Adthena", "Siobhan", "bKai/b"], "words are split, deduplicated and stripped of rejected characters")
    let prompt = sent["prompt"] as! String
    expect(prompt.contains("a Scottish accent") && prompt.contains("colour") && prompt.contains("coding assistants, emails.") &&
           prompt.contains("I say \"hello\".") && prompt.hasSuffix("prioritise.") && options.keywords.contains("organised"),
           "topics, context and accent form the prompt")
    options.language = "fr"
    expect(!options.prompt.contains("Scottish") && !options.keywords.contains("organised"), "accent only applies to English")
    options.language = "en"
    options.topics = Set(ListeningOptions.Topic.allCases)
    options.context = String(repeating: "👩‍👩‍👧‍👦", count: 5000)
    options.words = (0..<2000).map { "word\($0)" }.joined(separator: "\n")
    expect(options.prompt.unicodeScalars.count <= 1024 && options.keywords.count <= 1000 &&
           options.prompt.hasSuffix("prioritise."), "hints stay within API limits")
    expect(try JSONDecoder().decode(ListeningOptions.self, from: JSONEncoder().encode(options)) == options, "accuracy settings survive restart")
    let partial = try JSONDecoder().decode(ListeningOptions.self, from: Data(#"{"words":"Kai","accent":"Martian"}"#.utf8))
    expect(partial.words == "Kai" && partial.accent == .unspecified, "unknown saved values do not discard the rest")

    let socket = ScriptedSocket(refusesHints: true)
    let pair = AsyncStream<Data>.makeStream()
    pair.continuation.yield(Data([1, 2]))
    pair.continuation.finish()
    let text = try await LiveStream.run(socket: socket, chunks: pair.stream, options: options,
                                        refused: { await socket.update("refused") }) { _ in }
    let writes = await socket.writes
    let expected = [try Wire.update(options), try Wire.update()]
    expect(text == "Hi there!" && writes.count == 4 && Array(writes.prefix(2)) == expected,
           "refused hints fall back to a plain session without losing audio")
    expect(await socket.preview == "refused", "refused hints are reported")
}

private func checkUpdates() async throws {
    expect(PublishedRelease.isNewer("v1.10.0", than: "1.9.9") && PublishedRelease.isNewer("v2", than: "1.3.1") &&
           !PublishedRelease.isNewer("v1.3.1", than: "1.3.1") && !PublishedRelease.isNewer("v1.3", than: "1.3.1") &&
           !PublishedRelease.isNewer("latest", than: "1.3.1"), "release version comparison")
    let root = FileManager.default.temporaryDirectory.appending(path: "updates-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    func shell(_ script: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-ec", "export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t\n" + script]
        process.currentDirectoryURL = root
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw VoiceError("Fixture failed: " + script) }
    }
    func contents(_ path: String) -> String? {
        (try? String(contentsOf: root.appending(path: path), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    try shell("""
    git init -q -b main server; cd server; mkdir Sources; touch Sources/App.swift
    printf '.build/\nbuilt\n' > .gitignore; echo 'cp version built' > build.sh; echo 1 > version
    git add .; git commit -qm one; cd ..; git clone -q server copy
    git -C copy remote set-url origin '\(root.appending(path: "server").path)'
    """)
    let copy = root.appending(path: "copy")
    let checkout = SourceCheckout(folder: copy, trusted: [root.appending(path: "server").path])
    expect(try await checkout.check() == nil, "no update when the folder matches GitHub")
    expect(SourceCheckout(app: copy.appending(path: "Adthena Whispr.app")) != nil &&
           SourceCheckout(app: root.appending(path: "Adthena Whispr.app")) == nil, "only a source folder can rebuild itself")
    do {
        _ = try await SourceCheckout(folder: copy).check()
        fatalError("Unexpected remote accepted")
    } catch { expect(error is VoiceError, "refuse to build code from another repository") }
    try shell("cd server; echo 2 > version; git commit -qam two")
    let update = try await checkout.check()!
    expect(update.changes == ["two"], "update lists new commits")
    try shell("cd copy; echo mine > version")
    do {
        try await checkout.install(update)
        fatalError("Local work overwritten")
    } catch { expect(contents("copy/version") == "mine" && contents("copy/built") == nil, "uncommitted work blocks an update") }
    try shell("cd copy; git checkout -q version")
    try await checkout.install(update)
    expect(contents("copy/built") == "2", "update pulls and builds the new code")
    try shell("cd server; echo 3 > version; echo 'exit 1' > build.sh; git commit -qam three; mkdir -p ../copy/.build")
    let broken = try await checkout.check()!
    do {
        try await checkout.install(broken)
        fatalError("Broken build reported success")
    } catch { expect(contents("copy/version") == "2" && contents("copy/built") == "2", "failed build restores the previous code") }
    expect(try await checkout.check() == broken, "a failed update is offered again")
    try shell("cd copy; echo x > local; git add .; git commit -qm local")
    do {
        try await checkout.install(broken)
        fatalError("Diverged history merged")
    } catch { expect(contents("copy/local") == "x", "local commits are never discarded") }
}

@main
struct Checks {
    @MainActor static func main() async throws {
        try await checkCredentials()
        try await checkListening()
        try await checkUpdates()
        expect(Configuration.parse("X=foo\nexport OPENAI_API_KEY = 'a=b' # hi\r\n") == "a=b", "quoted .env values")
        expect(Configuration.parse("OPENAI_API_KEY=  ") == nil, "empty .env entry")
        expect(Configuration.parse("OPENAI_API_KEY=test # notice") == "test", "unquoted .env values")
        expect(AppPermission.accessibility.resetArguments == ["reset", "Accessibility", "com.adthena.whispr"] &&
               AppPermission.microphone.resetArguments == ["reset", "Microphone", "com.adthena.whispr"],
               "permission repair targets only the requested service and Adthena Whispr")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = TranscriptStore(directory: folder)
        expect(try storage.read() == nil, "empty transcript store on first launch")
        let first = Transcript(text: "First", spend: AudioSpend(seconds: 1))
        let second = Transcript(text: "Second 👋\nLine two.", spend: AudioSpend(seconds: 2.5))
        try storage.save(first)
        expect(try TranscriptStore(directory: folder).read() == first, "last transcript survives restart")
        try storage.save(second)
        expect(try storage.read() == second && FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1,
               "only the latest transcript persists, including Unicode and line breaks")
        let attributes = try FileManager.default.attributesOfItem(atPath: storage.file.path)
        expect(attributes[.posixPermissions] as? Int == 0o600, "saved transcript is owner-only")
        try storage.save(nil)
        expect(try storage.read() == nil, "clearing transcripts removes the saved record")
        var hold = HoldState()
        expect(hold.trigger(down: true) == .start && hold.trigger(down: true) == .none, "press once, ignore repeats")
        expect(hold.trigger(down: false) == .stop && hold.trigger(down: false) == .none, "one release per press")
        expect(hold.trigger(down: true) == .start && hold.interrupt() == .cancel &&
               hold.trigger(down: false) == .none, "cancel never commits")
        expect(hold.trigger(down: true, otherModifiers: true) == .none &&
               hold.trigger(down: false) == .none, "ignore existing shortcuts")
        expect(Set(Shortcut.allCases.map(\.code)).count == Shortcut.allCases.count && Shortcut.fn.code == 63,
               "unique keyboard codes and default Fn")
        expect(Phrases.apply("whisper=Whispr\nadthena whisper=Adthena Whispr\ndollar=$1\nAdthena Whispr=bad", to:
                "  ADTHENA Whisper, whisper and whispering, dollar. ") == "Adthena Whispr, Whispr and whispering, $1.",
               "longest whole phrase, case insensitive, literal text, no recursion")
        expect(Phrases.apply("c++=C++", to: "use c++!") == "use C++!", "punctuation in dictionary")
        var stats = Activity()
        let today = Date()
        stats.add("Hello there!", duration: 1, on: today)
        stats.add("one two three", duration: 2, on: Calendar.current.date(byAdding: .day, value: -2, to: today)!)
        stats.add("...", duration: 1, on: today)
        let persisted = try JSONDecoder().decode(Activity.self, from: JSONEncoder().encode(stats))
        expect(persisted.words == 5 && persisted.wpm == 100 && persisted.sessions == 2, "word counts and speaking speed")
        expect(persisted.week(ending: today).map { $0.1 } == [0,0,0,0,3,0,2], "weekly chart and persistence")
        let pricePage = """
        Model ID: `gpt-live-transcribe`
        ### Realtime audio duration
        | Metric | Price | Unit |
        | --- | ---: | --- |
        | Price | $0.017 | minute |
        ## Other
        | Price | $900 | minute |
        """
        let rate = LiveRate.published
        expect(LiveRate.parse(pricePage)?.perMinute == rate.perMinute, "published price parsed in model section")
        expect(LiveRate.parse(pricePage.replacingOccurrences(of: "gpt-live-transcribe", with: "other")) == nil &&
               LiveRate.parse(pricePage.replacingOccurrences(of: "minute", with: "second")) == nil &&
               LiveRate.parse(pricePage.replacingOccurrences(of: "0.017", with: "NaN")) == nil, "reject unexpected model, unit and invalid price")
        expect(abs(rate.cost(seconds: 3600) - 1.02) < 1e-10 &&
               LiveRate.usd(rate.cost(seconds: 32.7886667)) == "$0.0093" &&
               LiveRate.usd(rate.cost(seconds: 0.1)) == "<$0.0001", "hourly price and sub-cent formatting")
        let estimate = rate.estimate(words: 30_000, wpm: 150)
        expect(estimate?.duration == "3h 20m" && LiveRate.usd(estimate!.usd) == "$3.40" &&
               rate.estimate(words: 100, wpm: 0) == nil, "30,000 words at 150 WPM and invalid speed")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let april = calendar.date(from: DateComponents(year: 2026, month: 4, day: 1, hour: 1))!
        let march = calendar.date(byAdding: .day, value: -1, to: april)!
        var before = Activity()
        before.add("One minute", duration: 60, on: march, calendar: calendar)
        var ledger = Spending(previous: before)
        expect(ledger.days(7, through: april, calendar: calendar)[5].total.usd == 0.017, "preserve known pre-upgrade day")
        before.add("More", duration: 60, on: april, calendar: calendar)
        let unallocated = Spending(previous: before)
        expect(unallocated.undated.usd == 0.034 && unallocated.daily.isEmpty, "do not invent daily history")
        ledger.record(AudioSpend(seconds: 30), on: april, calendar: calendar)
        ledger.record(AudioSpend(seconds: 60, rate: LiveRate(perMinute: 0.02, checked: april)), on: april, calendar: calendar)
        ledger.record(AudioSpend(seconds: 0), on: april, calendar: calendar)
        let loaded = try JSONDecoder().decode(Spending.self, from: JSONEncoder().encode(ledger))
        expect(abs(loaded.lifetime.usd - 0.0455) < 1e-10 && loaded.lifetime.seconds == 150, "rate changes preserve past costs across launches")
        let days = loaded.days(30, through: april, calendar: calendar)
        expect(days.count == 30 && days[29].total.seconds == 90 && days[28].total.seconds == 60 &&
               Set(days.map(\.id)).count == 30, "daily totals and DST transition")
        expect(abs(loaded.month(through: april, calendar: calendar).usd - 0.0285) < 1e-10,
               "month to date excludes prior month")
        let future = calendar.date(byAdding: .day, value: 40, to: april)!
        ledger.record(AudioSpend(seconds: 1), on: future, calendar: calendar)
        expect(ledger.daily.count == 1 && ledger.lifetime.seconds == 151, "old daily data expires without losing lifetime totals")
        let audio = SentAudio()
        audio.wrote(24000)
        expect(audio.seconds == 0.5, "only sent mono PCM16 frames contribute to estimates")
        let usageEvent = try JSONDecoder().decode(Wire.Event.self, from: Data(#"{"type":"conversation.item.input_audio_transcription.completed","usage":{"type":"duration","seconds":0.7}}"#.utf8))
        audio.reconcile(usageEvent.usage)
        expect(audio.seconds == 0.7, "reported duration replaces local duration without double counting")
        for rate in [16000.0, 44100.0, 48000.0] {
            let channels: AVAudioChannelCount = rate == 44100 ? 2 : 1
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 10))!
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<Int(channels) {
                for index in 0..<Int(buffer.frameLength) {
                    buffer.floatChannelData![channel][index] = Float(0.5 * sin(Double(index) * 2 * .pi * 440 / rate))
                }
            }
            let encoder = try PCMEncoder(input: format)
            var seconds = 0.0
            var rms: Float = 0
            for _ in 0..<10 {
                let chunk = try encoder.encode(buffer)!
                seconds += chunk.duration
                rms += chunk.rms / 10
            }
            expect(abs(seconds - 1) < 0.01 && abs(rms - 0.35355) < 0.02,
                   "\(Int(rate)) Hz, \(channels) ch → 24 kHz mono PCM16 and meter")
        }
        let config = try JSONSerialization.jsonObject(with: Data(try Wire.update().utf8)) as! NSDictionary
        expect(config.value(forKeyPath: "session.audio.input.transcription.model") as? String == "gpt-live-transcribe" &&
               config.value(forKeyPath: "session.audio.input.transcription.delay") as? String == "minimal" &&
               config.value(forKeyPath: "session.audio.input.turn_detection") is NSNull, "live model and manual endpointing")
        let pair = AsyncStream<Data>.makeStream()
        let packets = [Data([0, 1]), Data([2, 3]), Data([254, 255])]
        packets.forEach { pair.continuation.yield($0) }
        pair.continuation.finish()
        let socket = ScriptedSocket()
        let deliveredAudio = SentAudio()
        let final = try await LiveStream.run(socket: socket, chunks: pair.stream, audio: deliveredAudio) { await socket.update($0) }
        expect(deliveredAudio.seconds == 6.0 / 48000, "live stream measures each transmitted byte once")
        let sent = await socket.writes
        expect(sent == [try Wire.update()] + packets.map(Wire.append) + [Wire.commit], "queued audio sent in order with one commit")
        let packet = try JSONSerialization.jsonObject(with: Data(sent[1].utf8)) as! [String: String]
        expect(Data(base64Encoded: packet["audio"]!) == packets[0], "audio payload round trip")
        expect(await socket.preview == "Hi there" && final == "Hi there!", "partial updates and authoritative final")
        let refusal = ScriptedSocket(serviceError: true)
        let refusedAudio = SentAudio()
        do {
            _ = try await LiveStream.run(socket: refusal, chunks: pair.stream, audio: refusedAudio) { _ in }
            fatalError("Missing key rejection")
        } catch let error as VoiceError {
            expect(error.message.contains("key"), "actionable authentication error")
        }
        expect(await refusal.writes == [try Wire.update()], "no audio, retry or alternate model on refusal")
        expect(refusedAudio.seconds == 0, "no estimated cost for refused sessions")
        let cancelled = ScriptedSocket()
        let session = Transcription(socket: cancelled)
        var delivered = false
        session.result = { _ in delivered = true }
        session.start()
        session.append(Data([1, 2]))
        session.cancel()
        try await Task.sleep(for: .milliseconds(50))
        let cancelledWrites = await cancelled.writes
        expect(!delivered && !cancelledWrites.contains(Wire.commit), "cancellation suppresses commit and result")
    }
}

import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

@MainActor
final class Meter: ObservableObject {
    enum Mode { case hidden, listening, finishing, notice, problem }
    @Published var mode: Mode = .hidden
    @Published var message = ""
    @Published var bars = Array(repeating: CGFloat(0.08), count: 23)
    @Published var seconds = 0
    @Published var estimate = 0.0
    var changed: () -> Void = {}
    private var dismissal: Task<Void, Never>?

    func show(_ mode: Mode, _ text: String = "") {
        dismissal?.cancel()
        message = text
        self.mode = mode
        if mode == .listening {
            seconds = 0
            estimate = 0
            bars = Array(repeating: 0.08, count: 23)
        }
        changed()
        if mode == .notice || mode == .problem {
            dismissal = Task { [weak self] in
                try? await Task.sleep(for: .seconds(mode == .problem ? 4 : 1.3))
                if !Task.isCancelled { self?.show(.hidden) }
            }
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    private static let defaults = UserDefaults.standard
    @Published var shortcut = Shortcut(rawValue: defaults.string(forKey: "shortcut") ?? "") ?? .fn {
        didSet {
            Self.defaults.set(shortcut.rawValue, forKey: "shortcut")
            hotkey.shortcut = shortcut
        }
    }
    @Published var preview = defaults.object(forKey: "preview") as? Bool ?? true {
        didSet { Self.defaults.set(preview, forKey: "preview") }
    }
    @Published var phrases = defaults.string(forKey: "phrases") ?? "" {
        didSet { Self.defaults.set(phrases, forKey: "phrases") }
    }
    @Published var listening = (try? JSONDecoder().decode(ListeningOptions.self, from: defaults.data(forKey: "listening") ?? Data())) ?? ListeningOptions() {
        didSet { Self.defaults.set(try? JSONEncoder().encode(listening), forKey: "listening") }
    }
    let updater = Updater()
    @Published var activity = (try? JSONDecoder().decode(Activity.self, from: defaults.data(forKey: "activity") ?? Data())) ?? Activity() {
        didSet { Self.defaults.set(try? JSONEncoder().encode(activity), forKey: "activity") }
    }
    @Published private(set) var rate = (try? JSONDecoder().decode(LiveRate.self, from: defaults.data(forKey: "rate") ?? Data())) ?? .published
    @Published private(set) var checkingRate = false
    @Published private(set) var rateFailed = false
    @Published private(set) var spending = Spending() {
        didSet { Self.defaults.set(try? JSONEncoder().encode(spending), forKey: "spending") }
    }
    private var lastPriceAttempt: Date?
    private var turnRate = LiveRate.published

    private let store = TranscriptStore()
    @Published private(set) var recent: [Transcript] = []
    @Published private(set) var rememberLast = defaults.object(forKey: "rememberLast") as? Bool ?? true
    @Published var section: SectionPage = .home
    @Published var restarting = false
    @Published private(set) var repairing = false
    var restart: () -> Void = {}
    private let credentials = Credentials()
    private var activeKey: String?
    @Published private(set) var keySource: KeySource = .loading
    @Published private(set) var connectionOK = false
    var hasKey: Bool { keySource.configured }
    var keyOperation: Bool { testing || keySource == .loading }
    @Published var hasMic = false
    @Published var trusted = false
    @Published var listeningForKey = false
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var issue: String?
    @Published var testing = false
    @Published var testMessage: String?
    @Published var busy = false
    var ready: Bool { hasKey && hasMic && trusted && listeningForKey }
    let hotkey = Hotkey()
    let meter = Meter()
    var openPanel: () -> Void = {}
    private let mic = Microphone()
    private var turn: Transcription?
    private var target: PasteTarget?
    private var duration = 0.0
    private var lastBuffer = Date()
    private var released = false
    private var elapsed: Timer?
    private var began = Date()
    private var sound = false

    init() {
        spending = (try? JSONDecoder().decode(Spending.self, from: Self.defaults.data(forKey: "spending") ?? Data()))
            ?? Spending(previous: activity)
        if rememberLast {
            do { if let saved = try store.read() { recent = [saved] } }
            catch { issue = "The saved transcript could not be read." }
        }
        hotkey.onPaste = { [weak self] in self?.pasteLast() }
        hotkey.shortcut = shortcut
        hotkey.onAction = { [weak self] action in
            switch action {
            case .start: self?.begin()
            case .stop: self?.release()
            case .cancel: self?.cancel()
            case .none: break
            }
        }
    }

    func setRememberLast(_ enabled: Bool) {
        do {
            try store.save(enabled ? recent.first : nil)
            rememberLast = enabled
            Self.defaults.set(enabled, forKey: "rememberLast")
        } catch { issue = "Couldn’t update the saved transcript. Check Application Support permissions." }
    }

    func clearRecent() {
        do {
            try store.save(nil)
            recent.removeAll()
        } catch { issue = "Couldn’t remove the saved transcript from this Mac." }
    }

    func pasteLast(into requestedTarget: PasteTarget? = nil) {
        guard !busy, let entry = recent.first else {
            if !busy { meter.show(.notice, "No transcript yet") }
            return
        }
        guard let target = requestedTarget ?? PasteTarget(), target.paste(entry.text) else {
            meter.show(.problem, "Select a non-password text field and try again.")
            return
        }
    }

    func refreshRate(force: Bool = false) {
        guard !checkingRate else { return }
        if !force {
            guard !Calendar.current.isDateInToday(rate.checked),
                  lastPriceAttempt.map({ Date().timeIntervalSince($0) > 3600 }) ?? true else { return }
        }
        lastPriceAttempt = Date()
        checkingRate = true
        rateFailed = false
        Task {
            defer { checkingRate = false }
            do {
                rate = try await LiveRate.fetch()
                Self.defaults.set(try JSONEncoder().encode(rate), forKey: "rate")
            } catch { rateFailed = true }
        }
    }

    func resetStatistics() {
        activity = Activity()
        spending = Spending()
    }

    func refresh() {
        refreshRate()
        updater.checkIfDue()
        let micOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let axOK = AXIsProcessTrusted()
        if hasMic != micOK { hasMic = micOK }
        if trusted != axOK { trusted = axOK }
        if !trusted {
            if listeningForKey { hotkey.uninstall(); listeningForKey = false }
            if busy { cancel() }
        } else {
            if !hasMic && busy { cancel() }
            let installed = hotkey.install()
            if listeningForKey != installed { listeningForKey = installed }
        }
        let enabled = SMAppService.mainApp.status == .enabled
        if enabled != login { login = enabled }
    }

    func allowMic() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { self.refresh() }
            }
        } else { settings("Privacy_Microphone") }
    }

    // Invoked only from the explicit repair confirmation. macOS still requires user consent.
    func repair(_ permission: AppPermission) {
        guard !repairing, !busy, Bundle.main.bundleIdentifier == "com.adthena.whispr" else { return }
        repairing = true
        issue = nil
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = permission.resetArguments
        reset.terminationHandler = { [weak self] process in
            let ok = process.terminationStatus == 0
            DispatchQueue.main.async {
                guard let self else { return }
                self.repairing = false
                if ok {
                    self.refresh()
                    if permission == .accessibility { self.allowAccess() }
                    else { self.allowMic() }
                } else {
                    self.issue = "macOS couldn’t reset access. In Privacy & Security, remove the old Adthena Whispr entry and add this app again."
                    self.settings("Privacy_" + permission.rawValue)
                }
            }
        }
        do { try reset.run() }
        catch {
            repairing = false
            issue = "Couldn’t start the macOS permission reset. Open Privacy & Security to update access."
        }
    }

    func allowAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        settings("Privacy_Accessibility")
    }

    private func settings(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            refresh()
        } catch { issue = "Login item unavailable. Check Login Items in System Settings." }
    }

    static func explain(_ error: Error) -> String {
        if let error = error as? VoiceError { return error.message }
        if let error = error as? URLError {
            switch error.code {
            case .timedOut: return "Live transcription timed out. Try again."
            case .badServerResponse, .userAuthenticationRequired:
                return "OpenAI rejected the connection. Check your key and live model access."
            default: break
            }
        }
        return "Couldn’t reach OpenAI Live. Check your connection and API key."
    }

    private func activate(_ credential: OpenAICredential?) {
        activeKey = credential?.key
        keySource = credential?.source ?? .missing
    }

    func loadCredential() async {
        guard !testing else { return }
        keySource = .loading
        testMessage = nil
        connectionOK = false
        do { activate(try await credentials.load()) }
        catch {
            keySource = .unavailable
            testMessage = Self.explain(error)
        }
    }

    func testConnection(replacement: String? = nil) {
        guard !keyOperation, !busy else { return }
        testing = true
        testMessage = nil
        connectionOK = false
        Task {
            defer { testing = false }
            do {
                if let replacement {
                    activate(try await credentials.testAndSave(replacement))
                    testMessage = "Connected to GPT Live Transcribe. Key saved in Keychain."
                    issue = nil
                } else if let activeKey {
                    try await LiveStream.testConnection(key: activeKey)
                    testMessage = "Connected to GPT Live Transcribe."
                } else { return }
                connectionOK = true
            } catch {
                testMessage = Self.explain(error) + (replacement != nil && hasKey ? " Your current key is unchanged." : "")
            }
        }
    }

    func removeKey() {
        guard keySource == .keychain, !keyOperation, !busy else { return }
        testing = true
        connectionOK = false
        testMessage = nil
        Task {
            defer { testing = false }
            do {
                activate(try await credentials.remove())
                testMessage = hasKey ? "Saved key removed. Using your existing environment key." : "Saved key removed from this Mac."
            } catch { testMessage = Self.explain(error) }
        }
    }

    private func begin() {
        guard turn == nil, !keyOperation else { return }
        guard ready, let key = activeKey else { openPanel(); return }
        guard let focus = PasteTarget() else {
            meter.show(.problem, "Select a non-password field in another app.")
            return
        }
        target = focus
        issue = nil
        released = false
        duration = 0
        sound = false
        began = Date()
        lastBuffer = began
        let session = Transcription(socket: OpenAISocket(key: key, session: Transcription.session), options: listening)
        turnRate = rate
        turn = session
        busy = true
        hotkey.cancellable = true
        meter.show(.listening)
        session.preview = { [weak self] text in
            guard let self, preview, !released else { return }
            meter.message = String(text.suffix(85))
        }
        session.optionsRefused = { [weak self] in
            self?.issue = "OpenAI didn’t accept your Accuracy settings, so this dictation ran without them. Check Accuracy and My words."
        }
        session.result = { [weak self, weak session] result in
            guard let self, let session, turn === session else { return }
            switch result {
            case .failure(let error): fail(Self.explain(error))
            case .success(let text): insert(text)
            }
        }
        session.start()
        mic.start { [weak self, weak session] result in
            guard let self, let session, turn === session else { return }
            switch result {
            case .failure: fail("Couldn’t record. Check the input device in Sound settings.")
            case .success(let chunk):
                session.append(chunk.pcm)
                duration += chunk.duration
                lastBuffer = Date()
                if chunk.rms > 0.001 { sound = true }
                if !released {
                    let level = min(1, max(0.08, CGFloat(sqrt(chunk.rms) * 3.6)))
                    meter.bars = Array(meter.bars.dropFirst()) + [level]
                    let estimate = turnRate.cost(seconds: session.audio.seconds)
                    if Int(estimate * 10000) != Int(meter.estimate * 10000) { meter.estimate = estimate }
                    if meter.seconds != Int(duration) { meter.seconds = Int(duration) }
                }
            }
        }
        elapsed = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date().timeIntervalSince(self.lastBuffer) > 4 {
                    self.fail("No microphone signal. Check the input device.")
                } else if Date().timeIntervalSince(self.began) >= 300 {
                    self.release()
                }
            }
        }
    }

    private func release() {
        guard let session = turn, !released else { return }
        released = true
        elapsed?.invalidate()
        meter.show(.finishing)
        mic.stop { [weak self, weak session] in
            guard let self, let session, turn === session else { return }
            guard duration >= 0.15, sound else {
                clear()
                meter.show(.notice, "No speech detected")
                return
            }
            session.finish()
        }
    }

    private func insert(_ raw: String) {
        let text = Phrases.apply(phrases, to: raw)
        guard !text.isEmpty else {
            clear()
            meter.show(.notice, "No speech detected")
            return
        }
        let destination = target
        activity.add(raw, duration: duration)
        recent = [Transcript(text: text, spend: currentSpend)] + recent.prefix(4)
        if rememberLast {
            do { try store.save(recent.first) }
            catch {
                try? store.save(nil)
                issue = "Transcript available until quit. Couldn’t save it to this Mac."
            }
        }
        clear()
        if destination?.paste(text) == true {
            meter.show(.hidden)
        } else {
            issue = "Focus changed. Press ⌃⌥V in the destination field to paste the last transcript."
            meter.show(.problem, "Focus changed. Copy from Adthena Whispr.")
        }
    }

    private var currentSpend: AudioSpend {
        AudioSpend(seconds: turn?.audio.seconds ?? 0, rate: turnRate)
    }

    private func clear() {
        let spend = currentSpend
        if spend.seconds > 0 { spending.record(spend, on: began) }
        if !released { mic.stop() }
        elapsed?.invalidate()
        turn?.cancel()
        turn = nil
        target = nil
        hotkey.cancellable = false
        busy = false
    }

    private func fail(_ text: String) {
        clear()
        issue = text
        meter.show(.problem, text)
    }

    func cancel() {
        guard busy else { return }
        clear()
        meter.show(.notice, "Cancelled")
    }
}

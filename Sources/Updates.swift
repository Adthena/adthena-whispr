import Foundation

struct AvailableUpdate: Equatable, Sendable {
    let revision: String
    let changes: [String]
}

// A copy of Adthena Whispr built inside its own Git folder. Updates pull and rebuild there.
struct SourceCheckout: Sendable {
    static let remotes: Set<String> = [
        "https://github.com/Adthena/adthena-whispr.git", "https://github.com/Adthena/adthena-whispr",
        "git@github.com:Adthena/adthena-whispr.git"
    ]
    let folder: URL
    var trusted = remotes

    init(folder: URL, trusted: Set<String> = remotes) {
        self.folder = folder
        self.trusted = trusted
    }

    init?(app: URL) {
        let parent = app.deletingLastPathComponent()
        guard [".git", "build.sh", "Sources"].allSatisfy({
            FileManager.default.fileExists(atPath: parent.appending(path: $0).path)
        }) else { return nil }
        self.init(folder: parent)
    }

    private func run(_ tool: String, _ arguments: [String]) async throws -> (ok: Bool, output: String) {
        let folder = folder
        return try await Task.detached {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.currentDirectoryURL = folder
            process.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0"]) { $1 }
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus == 0,
                    String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }

    private func git(_ arguments: String..., failure: String) async throws -> String {
        let limits = ["-c", "http.lowSpeedLimit=1000", "-c", "http.lowSpeedTime=20"]
        let result = try await run("/usr/bin/git", limits + arguments)
        guard result.ok else { throw VoiceError(failure) }
        return result.output
    }

    func check() async throws -> AvailableUpdate? {
        let remote = try await git("remote", "get-url", "origin", failure: "This folder isn’t connected to GitHub.")
        guard trusted.contains(remote) else { throw VoiceError("This folder’s Git remote isn’t the Adthena Whispr repository.") }
        _ = try await git("fetch", "--quiet", "origin", "+refs/heads/main:refs/remotes/origin/main",
                          failure: "Couldn’t reach GitHub. Check your connection and try again.")
        let revision = try await git("rev-parse", "refs/remotes/origin/main", failure: "Couldn’t read the latest version.")
        let log = try await git("log", "--format=%s", "HEAD..\(revision)", failure: "Couldn’t compare versions.")
        guard !log.isEmpty else { return nil }
        return AvailableUpdate(revision: revision, changes: log.components(separatedBy: "\n"))
    }

    // Installs exactly the revision shown to the user. Never discards local work.
    func install(_ update: AvailableUpdate) async throws {
        guard try await git("branch", "--show-current", failure: "Couldn’t read the current branch.") == "main" else {
            throw VoiceError("Switch the Adthena Whispr folder to the main branch, then try again.")
        }
        guard try await git("status", "--porcelain", failure: "Couldn’t check for local changes.").isEmpty else {
            throw VoiceError("The Adthena Whispr folder has changes that aren’t committed. Commit or set them aside, then try again.")
        }
        let previous = try await git("rev-parse", "HEAD", failure: "Couldn’t read the current version.")
        _ = try await git("merge", "--ff-only", "--quiet", update.revision,
                          failure: "This copy has commits that aren’t on GitHub. Merge them in Git, then try again.")
        let build = try await run("/bin/bash", ["build.sh"])
        guard build.ok else {
            let log = folder.appending(path: ".build/update.log")
            try? build.output.write(to: log, atomically: true, encoding: .utf8)
            _ = try await git("reset", "--keep", previous,
                              failure: "The build failed and the previous code couldn’t be restored. See .build/update.log.")
            throw VoiceError("The new version didn’t build, so your current version is unchanged. See .build/update.log in the Adthena Whispr folder.")
        }
    }
}

// Downloaded copies have no source folder, so they are pointed to the published release.
enum PublishedRelease {
    static let page = URL(string: "https://github.com/Adthena/adthena-whispr/releases/latest")!

    static func isNewer(_ tag: String, than current: String) -> Bool {
        func parts(_ text: String) -> [Int]? {
            let pieces = text.drop { $0 == "v" }.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return pieces.contains(nil) ? nil : pieces.compactMap { $0 }
        }
        guard let new = parts(tag), let old = parts(current) else { return false }
        for i in 0..<max(new.count, old.count) {
            let a = i < new.count ? new[i] : 0, b = i < old.count ? old[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    static func check(current: String) async throws -> AvailableUpdate? {
        struct Release: Decodable { let tag_name: String }
        let url = URL(string: "https://api.github.com/repos/Adthena/adthena-whispr/releases/latest")!
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONDecoder().decode(Release.self, from: data) else {
            throw VoiceError("Couldn’t reach GitHub. Check your connection and try again.")
        }
        guard isNewer(release.tag_name, than: current) else { return nil }
        return AvailableUpdate(revision: release.tag_name, changes: ["Adthena Whispr " + release.tag_name.drop { $0 == "v" }])
    }
}

@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle, checking, current, installing, restarting
        case available(AvailableUpdate)
        case failed(String)
    }
    private static let defaults = UserDefaults.standard
    @Published private(set) var state = State.idle
    @Published var automatic = defaults.object(forKey: "checkUpdates") as? Bool ?? true {
        didSet { Self.defaults.set(automatic, forKey: "checkUpdates") }
    }
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    let checkout = SourceCheckout(app: Bundle.main.bundleURL)
    var restart: () async -> Void = {}
    var available: Bool { if case .available = state { true } else { false } }
    var working: Bool { [.checking, .installing, .restarting].contains(state) }

    func checkIfDue() {
        let last = Self.defaults.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        guard automatic, !working, !available, Date().timeIntervalSince(last) > 86_400 else { return }
        check(quiet: true)
    }

    func check(quiet: Bool = false) {
        guard !working else { return }
        Self.defaults.set(Date(), forKey: "lastUpdateCheck")
        state = .checking
        Task {
            do {
                let update = if let checkout { try await checkout.check() }
                             else { try await PublishedRelease.check(current: version) }
                state = update.map(State.available) ?? .current
            } catch { state = quiet ? .idle : .failed(error.localizedDescription) }
        }
    }

    func install() {
        guard case .available(let update) = state, let checkout else { return }
        state = .installing
        Task {
            do {
                try await checkout.install(update)
                state = .restarting
                await restart()
                state = .failed("The update is built. Choose Quit & Reopen to start it.")
            } catch { state = .failed(error.localizedDescription) }
        }
    }
}

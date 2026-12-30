import Foundation

enum Configuration {
    static var file: URL {
        Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(".env")
    }

    static func parse(_ contents: String) -> String? {
        for line in contents.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            guard name == "OPENAI_API_KEY" || name == "export OPENAI_API_KEY" else { continue }
            var value = parts[1].trimmingCharacters(in: .whitespaces)
            if let quote = value.first, quote == "\"" || quote == "'" {
                guard let end = value.dropFirst().firstIndex(of: quote) else { return nil }
                value = String(value[value.index(after: value.startIndex)..<end])
            } else {
                value = String(value.prefix { !$0.isWhitespace && $0 != "#" })
            }
            return value.isEmpty || value.contains(where: { $0.isWhitespace }) ? nil : value
        }
        return nil
    }

    static var key: String? {
        if let key = ProcessInfo.processInfo.environment["OPENAI_API_KEY"], !key.isEmpty { return key }
        guard let contents = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return parse(contents)
    }
}

enum Shortcut: String, CaseIterable {
    case fn = "Fn / Globe"
    case command = "Right Command"
    case option = "Right Option"
    case control = "Right Control"
    case shift = "Right Shift"
    case f13 = "F13"
    case f14 = "F14"
    case f15 = "F15"
    case f16 = "F16"
    case f17 = "F17"
    case f18 = "F18"
    case f19 = "F19"

    var code: Int64 {
        switch self {
        case .fn: 63
        case .command: 54
        case .option: 61
        case .control: 62
        case .shift: 60
        case .f13: 105
        case .f14: 107
        case .f15: 113
        case .f16: 106
        case .f17: 64
        case .f18: 79
        case .f19: 80
        }
    }

    var modifier: Bool { code <= 63 }
    var label: String { self == .fn ? "Fn" : rawValue }
}

// A cancelled chord must stay cancelled until the physical key comes back up.
struct HoldState {
    enum Action { case start, stop, cancel, none }
    private(set) var held = false
    private(set) var active = false

    mutating func trigger(down: Bool, otherModifiers: Bool = false) -> Action {
        guard down != held else { return .none }
        held = down
        if down {
            active = !otherModifiers
            return active ? .start : .none
        }
        defer { active = false }
        return active ? .stop : .none
    }

    mutating func interrupt() -> Action {
        defer { active = false }
        return active ? .cancel : .none
    }
}

struct Phrases {
    // Each line maps a spoken phrase to literal text. Matches never cascade.
    static func apply(_ rules: String, to original: String) -> String {
        var entries: [String: String] = [:]
        for line in rules.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            let phrase = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = pair[1].trimmingCharacters(in: .whitespaces)
            if !phrase.isEmpty && !value.isEmpty { entries[phrase] = value }
        }
        let input = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entries.isEmpty else { return input }
        let terms = entries.keys.sorted { $0.count > $1.count }
            .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        guard let pattern = try? NSRegularExpression(
            pattern: #"(?<![\p{L}\p{N}_])(?:"# + terms + #")(?![\p{L}\p{N}_])"#,
            options: .caseInsensitive
        ) else { return input }
        var result = input
        for match in pattern.matches(in: input, range: NSRange(input.startIndex..., in: input)).reversed() {
            if let range = Range(match.range, in: input),
               let replacement = entries[input[range].lowercased()] {
                result = (result as NSString).replacingCharacters(in: match.range, with: replacement)
            }
        }
        return result
    }
}

struct Activity: Codable {
    var words = 0
    var seconds = 0.0
    var sessions = 0
    var daily: [Date: Int] = [:]
    var wpm: Int { seconds > 0 ? Int((60 * Double(words) / seconds).rounded()) : 0 }

    static func count(_ text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) {
            _, _, _, _ in count += 1
        }
        return count
    }

    mutating func add(_ text: String, duration: Double, on date: Date = Date(), calendar: Calendar = .current) {
        let n = Self.count(text)
        guard n > 0 else { return }
        sessions += 1
        words += n
        seconds += duration
        daily[calendar.startOfDay(for: date), default: 0] += n
        let oldest = calendar.date(byAdding: .day, value: -30, to: date) ?? date
        daily = daily.filter { $0.key >= oldest }
    }

    func week(ending date: Date = Date(), calendar: Calendar = .current) -> [(Date, Int)] {
        let day = calendar.startOfDay(for: date)
        return (-6...0).map {
            let d = calendar.date(byAdding: .day, value: $0, to: day) ?? day
            return (d, daily[d, default: 0])
        }
    }
}

struct VoiceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct Transcript: Identifiable, Codable, Equatable {
    let id: UUID
    let text: String
    let spend: AudioSpend
    let date: Date

    init(text: String, spend: AudioSpend, date: Date = Date()) {
        self.id = UUID()
        self.text = text
        self.spend = spend
        self.date = date
    }
}

// Keep one local, replaceable record. The remaining history is session-only.
struct TranscriptStore {
    let directory: URL
    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Adthena Whispr", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    var file: URL { directory.appending(path: "LastTranscript.json") }

    func read() throws -> Transcript? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(Transcript.self, from: Data(contentsOf: file))
    }

    func save(_ transcript: Transcript?) throws {
        let fs = FileManager.default
        guard let transcript else {
            if fs.fileExists(atPath: file.path) { try fs.removeItem(at: file) }
            return
        }
        try fs.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try fs.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try JSONEncoder().encode(transcript).write(to: file, options: .atomic)
        try fs.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

enum AppPermission: String, Identifiable {
    case accessibility = "Accessibility"
    case microphone = "Microphone"
    var id: String { rawValue }
    var resetArguments: [String] { ["reset", rawValue, "com.adthena.whispr"] }
}


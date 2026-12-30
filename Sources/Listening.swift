import Foundation

// What the user tells OpenAI before each dictation. The defaults send nothing extra.
struct ListeningOptions: Codable, Equatable, Sendable {
    enum Speed: String, Codable, CaseIterable, Sendable {
        case minimal, low, medium, high, xhigh

        var title: String {
            switch self {
            case .minimal: "Fastest"
            case .low: "Fast"
            case .medium: "Balanced"
            case .high: "Accurate"
            case .xhigh: "Most accurate"
            }
        }

        // Approximate time before the first live words, measured against the API in December 2026.
        var firstWords: String {
            switch self {
            case .minimal: "half a second"
            case .low: "0.8 seconds"
            case .medium: "1 second"
            case .high: "2 seconds"
            case .xhigh: "just over 2 seconds"
            }
        }
    }

    enum Topic: String, Codable, CaseIterable, Sendable {
        case coding = "Coding prompts"
        case email = "Emails"
        case chat = "Chat messages"
        case documents = "Documents"
        case notes = "Notes and ideas"

        var title: String {
            switch self {
            case .coding: "Coding"
            case .email: "Emails"
            case .chat: "Chat"
            case .documents: "Docs"
            case .notes: "Notes"
            }
        }

        var phrase: String {
            switch self {
            case .coding: "software development prompts for AI coding assistants"
            case .email: "emails"
            case .chat: "chat messages"
            case .documents: "documents"
            case .notes: "notes and ideas"
            }
        }
    }

    // OpenAI has no regional codes for English, so the accent travels in the prompt.
    enum Accent: String, Codable, CaseIterable, Sendable {
        case unspecified = "Not specified"
        case british = "British"
        case scottish = "Scottish"
        case welsh = "Welsh"
        case northernIrish = "Northern Irish"
        case irish = "Irish"
        case american = "American"
        case canadian = "Canadian"
        case australian = "Australian"
        case newZealand = "New Zealand"
        case indian = "Indian"
        case southAfrican = "South African"

        var prompt: String? {
            switch self {
            case .unspecified: nil
            case .american: "The speaker has an American accent. American English spelling: color, center, organize, realize, analyze, behavior, favorite, canceling, prioritize."
            case .canadian: "The speaker has a Canadian accent. Canadian English spelling: colour, centre, organize, realize, analyze, behaviour, favourite, cancelling, prioritize."
            default:
                // Example words matter: only asking for British spelling had little effect.
                "The speaker has \("AEIOU".contains(rawValue.prefix(1)) ? "an" : "a") \(rawValue) accent. British English spelling: colour, centre, organise, realise, analyse, behaviour, favourite, cancelling, prioritise."
            }
        }
    }

    // Spelling hints fade when the prompt covers other subjects. Sending the spellings
    // as keywords too kept them reliable in tests. OpenAI uses US spelling by default.
    private var spellings: [String] {
        guard language == "en" else { return [] }
        let shared = ["colour", "centre", "behaviour", "favourite", "labour", "cancelling", "catalogue", "dialogue", "grey"]
        switch accent {
        case .unspecified, .american: return []
        case .canadian: return shared
        default: return shared + ["organised", "realised", "analyse", "prioritise", "recognised", "optimised",
                                  "customised", "summarised", "apologise", "licence"]
        }
    }

    static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("ar", "Arabic"), ("yue", "Cantonese"), ("zh-cn", "Chinese (Simplified)"),
        ("zh-tw", "Chinese (Traditional)"), ("cs", "Czech"), ("da", "Danish"), ("nl", "Dutch"),
        ("fi", "Finnish"), ("fr", "French"), ("de", "German"), ("el", "Greek"), ("he", "Hebrew"),
        ("hi", "Hindi"), ("hu", "Hungarian"), ("id", "Indonesian"), ("it", "Italian"), ("ja", "Japanese"),
        ("ko", "Korean"), ("no", "Norwegian"), ("pl", "Polish"), ("pt", "Portuguese"), ("ro", "Romanian"),
        ("ru", "Russian"), ("es", "Spanish"), ("sv", "Swedish"), ("th", "Thai"), ("tr", "Turkish"),
        ("uk", "Ukrainian"), ("vi", "Vietnamese"), ("cy", "Welsh")
    ]
    static let contextLimit = 500
    static let keywordLimit = 500
    // The API rejects prompts over 1,024 characters.
    static let promptLimit = 1000

    var speed = Speed.minimal
    var topics: Set<Topic> = []
    var context = ""
    var words = ""
    var language = ""
    var accent = Accent.unspecified

    init() {}

    // Settings saved by another version keep every field this version understands.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        speed = (try? box.decode(Speed.self, forKey: .speed)) ?? .minimal
        topics = (try? box.decode(Set<Topic>.self, forKey: .topics)) ?? []
        context = (try? box.decode(String.self, forKey: .context)) ?? ""
        words = (try? box.decode(String.self, forKey: .words)) ?? ""
        language = (try? box.decode(String.self, forKey: .language)) ?? ""
        accent = (try? box.decode(Accent.self, forKey: .accent)) ?? .unspecified
    }

    var prompt: String {
        var parts: [String] = []
        let chosen = Topic.allCases.filter(topics.contains).map(\.phrase)
        if !chosen.isEmpty { parts.append("The speaker mostly dictates " + chosen.joined(separator: ", ") + ".") }
        let extra = context.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { parts.append(String(extra.prefix(Self.contextLimit))) }
        // The accent goes last, where it has the most effect, and is never cut off.
        let speech = language == "en" ? accent.prompt ?? "" : ""
        let room = Self.promptLimit - speech.unicodeScalars.count - 1
        let start = String(String.UnicodeScalarView(parts.joined(separator: " ").unicodeScalars.prefix(room)))
        return [start, speech].filter { !$0.isEmpty }.joined(separator: " ")
    }

    // The API rejects angle brackets and line breaks inside a keyword.
    var ownWords: [String] {
        var seen = Set<String>()
        let entries = words.split { $0.isNewline || $0 == "," }.map {
            String($0.filter { $0 != "<" && $0 != ">" }.prefix(100)).trimmingCharacters(in: .whitespaces)
        }
        return Array(entries.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(Self.keywordLimit))
    }

    var keywords: [String] {
        let mine = ownWords
        return mine + spellings.filter { !mine.contains($0) }
    }

    var transcription: [String: Any] {
        var fields: [String: Any] = ["model": "gpt-live-transcribe", "delay": speed.rawValue]
        if !prompt.isEmpty { fields["prompt"] = prompt }
        if !keywords.isEmpty { fields["keywords"] = keywords }
        if Self.languages.contains(where: { $0.code == language }) { fields["languages"] = [language] }
        return fields
    }
}

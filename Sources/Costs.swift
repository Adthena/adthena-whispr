import Foundation

struct LiveRate: Codable, Equatable {
    static let page = URL(string: "https://developers.openai.com/api/docs/models/gpt-live-transcribe")!
    static let published = LiveRate(perMinute: 0.017, checked: Date(timeIntervalSince1970: 1_798_541_160))
    let perMinute: Double
    let checked: Date

    func cost(seconds: Double) -> Double { seconds * perMinute / 60 }

    func estimate(words: Int, wpm: Int) -> AudioSpend? {
        guard (1...1_000_000_000).contains(words), (1...10_000).contains(wpm) else { return nil }
        return AudioSpend(seconds: Double(words) * 60 / Double(wpm), rate: self)
    }

    // Accept only the exact model's per-minute audio price, never a token price or tier limit.
    static func parse(_ document: String, now: Date = Date()) -> LiveRate? {
        let lines = document.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains("Model ID: `gpt-live-transcribe`"),
              let section = lines.firstIndex(of: "### Realtime audio duration") else { return nil }
        let rows = lines.dropFirst(section + 1).prefix { !$0.hasPrefix("#") }.compactMap { line -> Double? in
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == 3, cells[0] == "Price", cells[1].first == "$", cells[2] == "minute",
                  let rate = Double(cells[1].dropFirst()), rate.isFinite, rate > 0, rate < 10 else { return nil }
            return rate
        }
        guard rows.count == 1 else { return nil }
        return LiveRate(perMinute: rows[0], checked: now)
    }

    static func fetch() async throws -> LiveRate {
        let url = page.appendingPathExtension("md")
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        // Public documentation only. No API key, account data or dictation content.
        let (bytes, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == page.host, http.url?.scheme == "https",
              let rate = parse(String(decoding: bytes, as: UTF8.self)) else {
            throw URLError(.cannotParseResponse)
        }
        return rate
    }

    static func usd(_ amount: Double) -> String {
        if amount > 0 && amount < 0.0001 { return "<$0.0001" }
        let digits = amount == 0 || amount >= 1 ? 2 : 4
        return amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))
            .precision(.fractionLength(2...digits)))
    }
}

struct AudioSpend: Codable, Equatable {
    var seconds = 0.0
    var usd = 0.0

    init(seconds: Double = 0, rate: LiveRate = .published) {
        self.seconds = seconds
        usd = rate.cost(seconds: seconds)
    }

    mutating func add(_ other: Self) {
        seconds += other.seconds
        usd += other.usd
    }

    var duration: String {
        if seconds > 0 && seconds < 1 { return "<1s" }
        let whole = Int(seconds.rounded())
        if whole >= 3600 { return "\(whole / 3600)h \(whole / 60 % 60)m" }
        if whole >= 60 { return "\(whole / 60)m \(whole % 60)s" }
        return "\(whole)s"
    }
}

struct Spending: Codable {
    struct Day: Identifiable {
        let id: Date
        let total: AudioSpend
    }

    private(set) var lifetime = AudioSpend()
    private(set) var daily: [Date: AudioSpend] = [:]
    private(set) var undated = AudioSpend()

    init(previous: Activity = Activity()) {
        // The previous release kept only aggregate seconds. A day can be inferred
        // only when every counted word belongs to one known date.
        lifetime = AudioSpend(seconds: previous.seconds)
        if previous.daily.count == 1, let (date, count) = previous.daily.first, count == previous.words {
            daily[date] = lifetime
        } else {
            undated = lifetime
        }
    }

    mutating func record(_ spend: AudioSpend, on date: Date, calendar: Calendar = .current) {
        guard spend.seconds.isFinite, spend.seconds > 0 else { return }
        lifetime.add(spend)
        let day = calendar.startOfDay(for: date)
        daily[day, default: AudioSpend()].add(spend)
        if let cutoff = calendar.date(byAdding: .day, value: -30, to: day) {
            daily = daily.filter { $0.key >= cutoff }
        }
    }

    func days(_ count: Int, through now: Date, calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        return (0..<count).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return Day(id: date, total: daily[date] ?? AudioSpend())
        }
    }

    func month(through now: Date, calendar: Calendar = .current) -> AudioSpend {
        let start = calendar.dateInterval(of: .month, for: now)?.start ?? now
        return daily.reduce(into: AudioSpend()) { result, entry in
            if entry.key >= start && entry.key <= now { result.add(entry.value) }
        }
    }
}

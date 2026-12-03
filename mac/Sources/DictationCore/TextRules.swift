import Foundation

/// One finished dictation, as kept in History.
public struct Take: Codable, Equatable, Identifiable {
    public var ts: Int64          // milliseconds since 1970
    public var text: String
    public var raw: String
    public var words: Int
    public var audioS: Double
    public var sttMs: Int64
    public var polishMs: Int64
    public var app: String
    public var style: String
    public var id: String { "\(ts)|\(text)" }

    enum CodingKeys: String, CodingKey {
        case ts, text, raw, words, app, style
        case audioS = "audio_s", sttMs = "stt_ms", polishMs = "polish_ms"
    }

    public init(ts: Int64, text: String, raw: String, words: Int, audioS: Double, sttMs: Int64, polishMs: Int64, app: String, style: String) {
        self.ts = ts; self.text = text; self.raw = raw; self.words = words; self.audioS = audioS
        self.sttMs = sttMs; self.polishMs = polishMs; self.app = app; self.style = style
    }
}

public struct Stats: Equatable {
    public var totalWords = 0, dictations = 0, todayWords = 0, weekWords = 0, streakDays = 0, wpm = 0, minutesSaved = 0
    /// Words per day for the last 30 days, oldest first.
    public var days: [Int] = []
    public var apps: [(name: String, words: Int)] = []
    public static func == (a: Stats, b: Stats) -> Bool {
        a.totalWords == b.totalWords && a.dictations == b.dictations && a.todayWords == b.todayWords && a.weekWords == b.weekWords
            && a.streakDays == b.streakDays && a.wpm == b.wpm && a.minutesSaved == b.minutesSaved && a.days == b.days
            && a.apps.map(\.name) == b.apps.map(\.name) && a.apps.map(\.words) == b.apps.map(\.words)
    }
}

struct Rx {
    let re: NSRegularExpression
    init(_ pattern: String, _ options: NSRegularExpression.Options = []) { re = try! NSRegularExpression(pattern: pattern, options: options) }
    init?(user pattern: String, _ options: NSRegularExpression.Options = []) {
        guard let r = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        re = r
    }
    func all(_ s: String) -> [String] {
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }
    func hits(_ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }
    func replace(_ s: String, _ f: (String) -> String) -> String {
        let ns = s as NSString
        var out = "", at = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
            out += f(ns.substring(with: m.range))
            at = m.range.location + m.range.length
        }
        return out + ns.substring(from: at)
    }
    func replace(_ s: String, with literal: String) -> String { replace(s) { _ in literal } }
}

/// Text shaping and stats. Pure Foundation, shared with the tests.
public enum TextRules {
    private static let fillers = Rx("(?<![\\w'])(um+|uh+|erm+|uhm+|hmm+)(?![\\w'])[,.]?\\s*", .caseInsensitive)
    private static let paragraph = Rx(",?\\s*\\bnew paragraph\\b[,.]?\\s*", .caseInsensitive)
    private static let line = Rx(",?\\s*\\bnew line\\b[,.]?\\s*", .caseInsensitive)

    /// "what => replacement" lines; blank lines and # comments are skipped. Order is kept.
    public static func parsePairs(_ text: String) -> [(String, String)] {
        text.components(separatedBy: .newlines).compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { return nil }
            guard let r = line.range(of: "=>") else { return nil }
            let a = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            let b = line[r.upperBound...].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\n", with: "\n")
            return a.count < 2 ? nil : (a, b)
        }
    }

    private static func replaceWholePhrases(_ text: String, _ pairs: [(String, String)]) -> String {
        if pairs.isEmpty { return text }
        var map: [String: String] = [:]
        for (a, b) in pairs { map[a.lowercased()] = b }
        let alt = map.keys.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        return Rx("(?<!\\w)(\(alt))(?!\\w)", .caseInsensitive).replace(text) { map[$0.lowercased()] ?? $0 }
    }

    /// Cleanup of the raw transcript before it goes to the polish model.
    public static func clean(_ raw: String, fillers dropFillers: Bool, replacements: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if dropFillers { t = fillers.replace(t, with: "") }
        t = replaceWholePhrases(t, parsePairs(replacements))
        return Rx("[ \\t]{2,}").replace(t, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Last shaping before typing: spoken breaks, then snippets.
    public static func shape(_ text: String, spokenBreaks: Bool, snippets: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if spokenBreaks {
            // A marker after each spoken break, so only the word after a break is capitalized and other lines keep their shape.
            t = paragraph.replace(t, with: "\n\n\u{1}")
            t = line.replace(t, with: "\n\u{1}")
            var out = "", up = false
            for ch in t {
                if ch == "\u{1}" { up = true; continue }
                out += up ? ch.uppercased() : String(ch)
                up = false
            }
            t = out
        }
        let pairs = parsePairs(snippets)
        let bare = t.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!?, ").union(.whitespacesAndNewlines))
        if !bare.isEmpty, let hit = pairs.first(where: { $0.0.lowercased() == bare }) { return hit.1 }
        return replaceWholePhrases(t, pairs)
    }

    /// Terms from the dictionary text: comma or line separated, # comments skipped, at most 100.
    public static func vocabularyTerms(_ text: String) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for line in text.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            for part in line.components(separatedBy: ",") {
                let t = part.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty && seen.insert(t).inserted { out.append(t) }
            }
        }
        return Array(out.prefix(100))
    }

    /// Terms for the speech model to spell right: the dictionary, what corrections turn into,
    /// and names already written next to the cursor. At most `max`, dictionary first.
    public static func biasTerms(vocabulary: String, replacements: String, nearby: String, max: Int = 100) -> [String] {
        var seen = Set<String>(), out: [String] = []
        func add(_ s: String) { if seen.insert(s).inserted { out.append(s) } }
        vocabularyTerms(vocabulary).forEach(add)
        for (_, to) in parsePairs(replacements) where (2...40).contains(to.count) && !to.contains("\n") { add(to) }
        names(nearby).prefix(25).forEach(add)
        return Array(out.prefix(max))
    }

    /// Words that look like names or terms: capitalised away from a sentence start, or with inner capitals or digits.
    public static func names(_ text: String) -> [String] {
        var seen = Set<String>(), out: [String] = []
        var sentenceStart = true
        for w in Rx("[\\p{L}\\p{N}][\\p{L}\\p{N}'’-]*|[.!?\\n]").all(text) {
            if w.count == 1, ".!?\n".contains(w) { sentenceStart = true; continue }
            let inner = w.dropFirst().contains { $0.isUppercase || $0.isNumber } && w.contains { $0.isLetter }
            let capital = (w.first?.isUppercase ?? false) && !sentenceStart
            if (3...40).contains(w.count) && (inner || capital) && !["I'm", "I'll", "I've", "I'd"].contains(w) && seen.insert(w).inserted { out.append(w) }
            sentenceStart = false
        }
        return out
    }

    public static func words(_ text: String) -> Int { text.split(whereSeparator: { $0.isWhitespace }).count }

    /// Style for the app being typed into: first rule whose pattern matches the app wins.
    public static func styleFor(app: String, rules: [(String, String)], styles: [String], fallback: String) -> String {
        if !app.isEmpty {
            for (pattern, style) in rules where styles.contains(style) {
                if let rx = Rx(user: pattern, .caseInsensitive), rx.hits(app) { return style }
            }
        }
        return styles.contains(fallback) ? fallback : (styles.first ?? "natural")
    }

    /// The polish model must return the same dictation, not an answer or an essay:
    /// about the same length (shorter is fine, corrections drop words), and mostly words that were said.
    /// `known` is text whose words may appear without having been heard, such as the dictionary.
    public static func polishIsSane(raw: String, polished: String, known: String = "") -> Bool {
        let r = words(raw), p = words(polished)
        if p == 0 { return false }
        if r <= 3 { return p <= 12 }
        if Double(p) < Double(r) * 0.3 || Double(p) > Double(r) * 1.6 + 6 { return false }
        func content(_ t: String) -> [String] { Rx("\\p{L}{4,}").all(t.lowercased()) }
        let said = Set(content(raw) + content(known))
        let out = content(polished)
        if out.count < 5 { return true }
        // A word counts as said when it shares its first four letters with one that was: "wanna" and "wanted".
        let stems = Set(said.map { String($0.prefix(4)) })
        let fresh = out.filter { !said.contains($0) && !stems.contains(String($0.prefix(4))) }.count
        return Double(fresh) <= Double(out.count) * 0.35
    }

    /// Time saved is against typing at 40 words a minute.
    public static func stats(_ takes: [Take], now: Date = Date(), calendar: Calendar = .current) -> Stats {
        var perDay: [Date: Int] = [:], perApp: [String: Int] = [:]
        var words = 0, audio = 0.0
        for t in takes {
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(t.ts) / 1000))
            perDay[day, default: 0] += t.words
            perApp[t.app.isEmpty ? "unknown" : t.app, default: 0] += t.words
            words += t.words; audio += t.audioS
        }
        let today = calendar.startOfDay(for: now)
        let keys = (0..<400).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var streak = 0
        var i = perDay[keys[0]] != nil ? 0 : 1
        while i < keys.count, perDay[keys[i]] != nil { streak += 1; i += 1 }
        var s = Stats()
        s.totalWords = words; s.dictations = takes.count; s.todayWords = perDay[keys[0]] ?? 0
        s.weekWords = keys.prefix(7).reduce(0) { $0 + (perDay[$1] ?? 0) }
        s.streakDays = streak
        s.wpm = audio >= 1 ? Int((Double(words) / (audio / 60)).rounded()) : 0
        s.minutesSaved = max(0, Int((Double(words) / 40 - audio / 60).rounded()))
        s.days = keys.prefix(30).reversed().map { perDay[$0] ?? 0 }
        s.apps = perApp.sorted { $0.value > $1.value }.prefix(6).map { (name: $0.key, words: $0.value) }
        return s
    }
}

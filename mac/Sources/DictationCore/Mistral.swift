import Foundation

/// The Mistral calls the app makes. Blocking; call off the main thread.
public final class Mistral {
    public struct ApiError: Error, LocalizedError, Equatable {
        public let code: Int
        public let message: String
        public var errorDescription: String? { message }
    }
    /// The request never got an answer: no connection, timeout.
    public struct NetworkError: Error, LocalizedError {
        public var errorDescription: String? { "No connection to Mistral." }
    }

    public static let defaultBase = "https://api.mistral.ai/v1"
    private let key: String, base: String, session: URLSession

    public init(key: String, base: String = Mistral.defaultBase, session: URLSession = .shared) {
        self.key = key; self.base = base; self.session = session
    }

    private func request(_ path: String, timeout: TimeInterval) throws -> URLRequest {
        guard let url = URL(string: base + path) else { throw NetworkError() }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return r
    }

    private func send(_ r: URLRequest) throws -> [String: Any] {
        let done = DispatchSemaphore(value: 0)
        var data: Data?, response: URLResponse?
        session.dataTask(with: r) { d, resp, _ in data = d; response = resp; done.signal() }.resume()
        done.wait()
        guard let http = response as? HTTPURLResponse else { throw NetworkError() }
        let json = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any] ?? [:]
        guard (200...299).contains(http.statusCode) else {
            let detail = (json["message"] as? String) ?? (json["detail"] as? String) ?? ""
            switch http.statusCode {
            case 401, 403: throw ApiError(code: http.statusCode, message: "Mistral rejected the key.")
            case 429: throw ApiError(code: 429, message: "Mistral rate limit reached. Try again in a moment.")
            default: throw ApiError(code: http.statusCode, message: "Mistral error \(http.statusCode). \(detail.prefix(160))".trimmingCharacters(in: .whitespaces))
            }
        }
        return json
    }

    /// Speech to text. `wav` is a complete WAV file.
    public func transcribe(wav: Data, model: String, language: String, bias: [String] = []) throws -> String {
        let boundary = "----cornerstone\(UInt64.random(in: 0...UInt64.max))"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("model", model)
        let lang = language.trimmingCharacters(in: .whitespaces)
        if !lang.isEmpty { field("language", lang) }
        // Names and terms the speech model should spell this way; one field per term.
        for term in bias { field("context_bias", term.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")) }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"take.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wav)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        var r = try request("/audio/transcriptions", timeout: 120)
        r.httpMethod = "POST"
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        // An answer without a transcript is an error, not silence, so the take is kept.
        guard let text = (try send(r))["text"] as? String else { throw ApiError(code: 200, message: "Mistral sent no transcript.") }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Cleanup of a transcript in the given style. Returns the model's text, unchecked.
    /// `before` is what is already written ahead of the cursor: read by the model, never returned.
    public func polish(raw: String, model: String, system: String, styleName: String, styleText: String, vocabulary: String, before: String = "") throws -> String {
        var sys = system
        let terms = TextRules.vocabularyTerms(vocabulary)
        if !terms.isEmpty { sys += "\n\n## Vocabulary list\n" + terms.joined(separator: ", ") }
        sys += "\n\n## Output\nReply with a JSON object and nothing else: {\"text\": \"<the final text to insert>\"}."
            + "\nThe text is only the new dictation. Never repeat or rewrite anything from <already_written>."
        var user = "Style: \(styleName). \(styleText)\n\n"
        if !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { user += "<already_written>\n\(before.suffix(600))\n</already_written>\n\n" }
        user += "<transcript>\n\(raw)\n</transcript>"
        let payload: [String: Any] = [
            "model": model, "temperature": 0, "response_format": ["type": "json_object"],
            "messages": [["role": "system", "content": sys], ["role": "user", "content": user]],
        ]
        var r = try request("/chat/completions", timeout: 45)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let choices = (try send(r))["choices"] as? [[String: Any]]
        let content = (choices?.first?["message"] as? [String: Any])?["content"] as? String ?? ""
        // A reply that is not the asked-for object is refused: the caller types what was heard.
        let object = (try? JSONSerialization.jsonObject(with: Data(content.utf8))) as? [String: Any]
        let text = object?["text"] as? String ?? ""
        return Rx("</?(transcript|already_written)>").replace(text, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Rewrites `selection` according to the spoken `instruction`. Returns the replacement text, or empty if the reply was malformed.
    public func rewrite(selection: String, instruction: String, model: String, styleName: String, styleText: String, vocabulary: String) throws -> String {
        var sys = """
        You edit the text inside <selected_text> following the spoken instruction in <instruction>.
        Return only the replacement text, with no commentary, preamble, or surrounding quotes.
        Preserve names, numbers, links, and facts from <selected_text> unless the instruction asks to change them.
        """
        let terms = TextRules.vocabularyTerms(vocabulary)
        if !terms.isEmpty { sys += "\n\n## Vocabulary list\n" + terms.joined(separator: ", ") }
        sys += "\n\n## Output\nReply with a JSON object and nothing else: {\"text\": \"<the rewritten text>\"}."
        let user = "Style: \(styleName). \(styleText)\n\n<selected_text>\n\(selection.prefix(6000))\n</selected_text>\n\n<instruction>\n\(instruction)\n</instruction>"
        let payload: [String: Any] = [
            "model": model, "temperature": 0, "response_format": ["type": "json_object"],
            "messages": [["role": "system", "content": sys], ["role": "user", "content": user]],
        ]
        var r = try request("/chat/completions", timeout: 45)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let choices = (try send(r))["choices"] as? [[String: Any]]
        let content = (choices?.first?["message"] as? [String: Any])?["content"] as? String ?? ""
        let object = (try? JSONSerialization.jsonObject(with: Data(content.utf8))) as? [String: Any]
        let text = object?["text"] as? String ?? ""
        return Rx("</?(selected_text|instruction)>").replace(text, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public struct Budget: Equatable { public let initial: Double, usedPercent: Double, resetAt: String }

    public struct Account {
        public let models: [String]
        public let vibe: Budget?, api: Budget?
        public var speechModels: [String] { models.filter { $0.localizedCaseInsensitiveContains("voxtral") && $0.localizedCaseInsensitiveContains("transcribe") } }
        private func pick(_ list: [String], current: String) -> String? {
            if list.contains(current) { return current }
            return list.first { $0.localizedCaseInsensitiveContains("small") } ?? list.first { $0.localizedCaseInsensitiveContains("mini") } ?? list.first
        }
        public func bestOfflineSpeech(current: String) -> String? { pick(speechModels.filter { !$0.localizedCaseInsensitiveContains("realtime") }, current: current) }
        public func bestRealtimeSpeech(current: String) -> String? { pick(speechModels.filter { $0.localizedCaseInsensitiveContains("realtime") }, current: current) }
        public func message(selected: String?) -> String {
            let speech = speechModels.isEmpty ? "No Voxtral speech model is exposed to this key." : "Speech: " + speechModels.prefix(5).joined(separator: ", ")
            let budget = vibe.map { " Vibe usage: \(Mistral.formatPercent($0.usedPercent))%, resets \($0.resetAt.prefix(10))." } ?? " Vibe budget detail is not exposed to this key."
            let choice = selected.map { " Using \($0)." } ?? ""
            return "Mistral key works. Key type cannot be verified from this endpoint.\(budget) \(speech)\(choice)"
        }
    }

    /// Models exposed to this key, plus budgets when it has the billing permission.
    public func inspectAccount() throws -> Account {
        let data = (try send(try request("/models", timeout: 15)))["data"] as? [[String: Any]] ?? []
        let ids = data.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
        var vibe: Budget?, api: Budget?
        do {
            let json = try send(try request("/billing/budget", timeout: 15))
            vibe = Mistral.parseBudget(json["vibe_budget"]); api = Mistral.parseBudget(json["api_budget"])
        } catch let e as ApiError {
            // Most inference keys cannot read organization billing. The key itself still works.
            if ![401, 403, 404].contains(e.code) { throw e }
        }
        return Account(models: ids, vibe: vibe, api: api)
    }

    private static func parseBudget(_ any: Any?) -> Budget? {
        guard let o = any as? [String: Any] else { return nil }
        return Budget(initial: (o["initial_budget"] as? NSNumber)?.doubleValue ?? 0, usedPercent: (o["usage_percentage"] as? NSNumber)?.doubleValue ?? 0, resetAt: o["reset_at"] as? String ?? "")
    }
    static func formatPercent(_ x: Double) -> String { x == x.rounded() ? String(Int(x)) : String(format: "%.1f", x) }

    /// A complete 16 kHz mono 16-bit WAV file around raw PCM.
    public static func wav(_ pcm: Data, rate: Int = 16000) -> Data {
        var out = Data(capacity: pcm.count + 44)
        func le32(_ v: Int) { out.append(contentsOf: [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]) }
        func le16(_ v: Int) { out.append(contentsOf: [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)]) }
        out.append("RIFF".data(using: .ascii)!); le32(36 + pcm.count); out.append("WAVEfmt ".data(using: .ascii)!)
        le32(16); le16(1); le16(1); le32(rate); le32(rate * 2); le16(2); le16(16)
        out.append("data".data(using: .ascii)!); le32(pcm.count); out.append(pcm)
        return out
    }
}

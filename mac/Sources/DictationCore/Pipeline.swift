import Foundation

/// One take from audio to the text that gets typed.
public enum Pipeline {
    public struct TooShort: Error, LocalizedError { public init() {}; public var errorDescription: String? { "Nothing recorded. Hold the key a little longer." } }
    public struct Silent: Error, LocalizedError { public init() {}; public var errorDescription: String? { "Did not hear anything." } }

    /// A dropped connection, a rate limit or a server error is worth another try; a refused key is not.
    public static func transient(_ e: Error) -> Bool {
        if let api = e as? Mistral.ApiError { return api.code == 429 || api.code >= 500 }
        return e is Mistral.NetworkError
    }

    /// Runs `call`, again after each of `waits` seconds while it fails in a way that may pass.
    public static func retrying<T>(_ waits: [TimeInterval], _ call: () throws -> T) throws -> T {
        for w in waits {
            do { return try call() } catch { if !transient(error) { throw error } }
            Thread.sleep(forTimeInterval: w)
        }
        return try call()
    }

    /// `nearby` is the text around the cursor and `before` the part ahead of it; both empty when the user has not allowed reading it.
    /// `live` is the transcript of a realtime session that finished.
    public static func run(store: Store, pcm: Data, app: String, api: Mistral? = nil, nearby: String = "", before: String = "",
                           waits: [TimeInterval] = [0.7, 2], live: String? = nil) throws -> Take {
        let seconds = Double(pcm.count) / 2 / Double(Live.rate)
        if seconds < 0.4 { throw TooShort() }
        let api = api ?? Mistral(key: store.apiKey)
        let t0 = Date()
        // The realtime session already has the words; without them the recording goes up as a file.
        let heard: String
        if let live { heard = live } else {
            let wav = Mistral.wav(pcm)
            let bias = TextRules.biasTerms(vocabulary: store.vocabulary, replacements: store.replacements, nearby: nearby)
            heard = try retrying(waits) { try api.transcribe(wav: wav, model: store.sttModel, language: store.language, bias: bias) }
        }
        let t1 = Date()
        let raw = TextRules.clean(heard, fillers: store.fillers, replacements: store.replacements)
        if raw.isEmpty { throw Silent() }
        let styles = store.styles
        let style = TextRules.styleFor(app: app, rules: store.appRules, styles: styles.map { $0.0 }, fallback: store.defaultStyle)
        var text = raw
        if store.polish {
            // A failed or implausible cleanup must not cost the take: type what was heard.
            if let out = try? api.polish(raw: raw, model: store.polishModel, system: store.polishSystem, styleName: style,
                                         styleText: styles.first { $0.0 == style }?.1 ?? "", vocabulary: store.vocabulary, before: before),
               TextRules.polishIsSane(raw: raw, polished: out, known: store.vocabulary + " " + store.replacements) { text = out }
        }
        let t2 = Date()
        text = TextRules.shape(text, spokenBreaks: store.spokenBreaks, snippets: store.snippets)
        return Take(ts: Int64(Date().timeIntervalSince1970 * 1000), text: text, raw: raw, words: TextRules.words(text),
                    audioS: (seconds * 10).rounded() / 10, sttMs: Int64(t1.timeIntervalSince(t0) * 1000), polishMs: Int64(t2.timeIntervalSince(t1) * 1000),
                    app: app, style: style)
    }
}

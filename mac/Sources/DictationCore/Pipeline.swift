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

    /// True when the take is long (25+ s) or has a high background noise floor, so the file speech model is worth trying over realtime.
    public static func shouldUseBatch(pcm: Data, seconds: Double) -> Bool {
        if seconds >= 25 { return true }
        let frameSamples = Live.rate / 20 // 50 ms frames
        let frameBytes = frameSamples * 2
        let count = pcm.count / frameBytes
        guard count >= 6 else { return false }
        var levels: [Double] = []
        levels.reserveCapacity(count)
        pcm.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: Int16.self).baseAddress else { return }
            for f in 0..<count {
                var sum = 0.0
                let start = f * frameSamples
                for i in 0..<frameSamples {
                    let v = Double(base[start + i]) / 32768.0
                    sum += v * v
                }
                levels.append((sum / Double(frameSamples)).squareRoot())
            }
        }
        levels.sort()
        let floor = levels[levels.count / 5]           // 20th percentile: background floor
        let peak = levels[(levels.count * 9) / 10]     // 90th percentile: speech peak
        return floor > 0.025 && peak / max(floor, 0.0001) < 3.5
    }

    /// `nearby` is the text around the cursor and `before` the part ahead of it; both empty when the user has not allowed reading it.
    /// `selected` is highlighted text to rewrite when the spoken take is an edit instruction.
    /// `live` is the transcript of a realtime session that finished.
    public static func run(store: Store, pcm: Data, app: String, api: Mistral? = nil, nearby: String = "", before: String = "",
                           selected: String = "", waits: [TimeInterval] = [0.7, 2], live: String? = nil) throws -> Take {
        let seconds = Double(pcm.count) / 2 / Double(Live.rate)
        if seconds < 0.4 { throw TooShort() }
        let api = api ?? Mistral(key: store.apiKey)
        let t0 = Date()
        let bias = TextRules.biasTerms(vocabulary: store.vocabulary, replacements: store.replacements, nearby: nearby + " " + selected)
        // Realtime is the fast path; long or noisy takes try the file model and keep the live result if upload fails.
        let heard: String
        if let live {
            if store.qualityFallback && shouldUseBatch(pcm: pcm, seconds: seconds) {
                let wav = Mistral.wav(pcm)
                if let better = try? retrying(waits, { try api.transcribe(wav: wav, model: store.sttModel, language: store.language, bias: bias) }),
                   !TextRules.clean(better, fillers: store.fillers, replacements: store.replacements).isEmpty {
                    heard = better
                } else {
                    heard = live
                }
            } else {
                heard = live
            }
        } else {
            let wav = Mistral.wav(pcm)
            heard = try retrying(waits) { try api.transcribe(wav: wav, model: store.sttModel, language: store.language, bias: bias) }
        }
        let t1 = Date()
        let raw = TextRules.clean(heard, fillers: store.fillers, replacements: store.replacements)
        if raw.isEmpty { throw Silent() }
        let styles = store.styles
        let style = TextRules.styleFor(app: app, rules: store.appRules, styles: styles.map { $0.0 }, fallback: store.defaultStyle)
        let styleText = styles.first { $0.0 == style }?.1 ?? ""
        let trimmedSelection = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = raw
        var usedStyle = style
        if store.rewriteSelected && !trimmedSelection.isEmpty {
            let rewritten = try retrying(waits) {
                try api.rewrite(selection: selected, instruction: raw, model: store.polishModel, styleName: style, styleText: styleText, vocabulary: store.vocabulary)
            }
            guard !rewritten.isEmpty else { throw Mistral.ApiError(code: 200, message: "Mistral could not rewrite the selection.") }
            text = rewritten
            usedStyle = "rewrite"
        } else {
            if store.polish {
                // A failed or implausible cleanup must not cost the take: type what was heard.
                if let out = try? api.polish(raw: raw, model: store.polishModel, system: store.polishSystem, styleName: style,
                                             styleText: styleText, vocabulary: store.vocabulary, before: before),
                   TextRules.polishIsSane(raw: raw, polished: out, known: store.vocabulary + " " + store.replacements) { text = out }
            }
            text = TextRules.shape(text, spokenBreaks: store.spokenBreaks, snippets: store.snippets)
        }
        let t2 = Date()
        return Take(ts: Int64(Date().timeIntervalSince1970 * 1000), text: text, raw: raw, words: TextRules.words(text),
                    audioS: (seconds * 10).rounded() / 10, sttMs: Int64(t1.timeIntervalSince(t0) * 1000), polishMs: Int64(t2.timeIntervalSince(t1) * 1000),
                    app: app, style: usedStyle)
    }
}

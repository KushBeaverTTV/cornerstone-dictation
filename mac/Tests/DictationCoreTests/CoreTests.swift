import XCTest
@testable import DictationCore

/// Stand-in for Mistral's HTTP API: answers from `routes`, records what was sent.
final class StubAPI: URLProtocol {
    struct Seen { let path: String, auth: String, body: String }
    static var routes: [String: [(Int, String)]] = [:]   // path -> replies, the last one repeats
    static var seen: [Seen] = []
    static let lock = NSLock()

    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubAPI.self]
        return URLSession(configuration: c)
    }
    static func reset(_ r: [String: [(Int, String)]]) { lock.lock(); routes = r; seen = []; lock.unlock() }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let s = request.httpBodyStream {
            s.open()
            var buf = [UInt8](repeating: 0, count: 65536)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; body.append(buf, count: n) }
            s.close()
        }
        let path = request.url!.path
        StubAPI.lock.lock()
        StubAPI.seen.append(Seen(path: path, auth: request.value(forHTTPHeaderField: "Authorization") ?? "", body: String(decoding: body, as: UTF8.self)))
        var replies = StubAPI.routes[path] ?? [(404, "{}")]
        let reply = replies[0]
        if replies.count > 1 { replies.removeFirst(); StubAPI.routes[path] = replies }
        StubAPI.lock.unlock()
        if reply.0 == 0 { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let resp = HTTPURLResponse(url: request.url!, statusCode: reply.0, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

func chat(_ content: String) -> String {
    let d = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
    return String(decoding: d, as: UTF8.self)
}

final class TextRulesTests: XCTestCase {
    func testCleanDropsFillersAndAppliesCorrections() {
        XCTAssertEqual(TextRules.clean("Um, so uh I use corner stone daily", fillers: true, replacements: "corner stone => Cornerstone"), "so I use Cornerstone daily")
        XCTAssertEqual(TextRules.clean("umbrella hummus", fillers: true, replacements: ""), "umbrella hummus")
    }
    func testShapeBreaksAndSnippets() {
        XCTAssertEqual(TextRules.shape("Hello new paragraph world new line again", spokenBreaks: true, snippets: ""), "Hello\n\nWorld\nAgain")
        XCTAssertEqual(TextRules.shape("git status\n  ls -la", spokenBreaks: true, snippets: ""), "git status\n  ls -la")
        XCTAssertEqual(TextRules.shape("New line.", spokenBreaks: true, snippets: ""), "\n")
        XCTAssertEqual(TextRules.shape("Thanks new paragraph", spokenBreaks: true, snippets: ""), "Thanks\n\n")
        XCTAssertEqual(TextRules.shape("My address.", spokenBreaks: true, snippets: "my address => 1 Main St\\nSpringfield"), "1 Main St\nSpringfield")
        XCTAssertEqual(TextRules.shape("send it to my email please", spokenBreaks: false, snippets: "my email => a@b.co"), "send it to a@b.co please")
    }
    func testBiasTermsOrderAndNames() {
        let terms = TextRules.biasTerms(vocabulary: "# c\nCornerstone, Voxtral", replacements: "kush beaver => KushBeaver", nearby: "Hi there. Talk to DeShawn about iOS17 today.")
        XCTAssertEqual(terms, ["Cornerstone", "Voxtral", "KushBeaver", "DeShawn", "iOS17"])
        XCTAssertEqual(TextRules.biasTerms(vocabulary: (1...150).map { "t\($0)" }.joined(separator: ","), replacements: "", nearby: "").count, 100)
    }
    func testStyleForFirstMatchingRule() {
        let rules = [("discord|slack", "chat"), ("mail", "email"), ("(bad", "code")]
        XCTAssertEqual(TextRules.styleFor(app: "Slack com.tinyspeck.slackmacgap", rules: rules, styles: ["natural", "chat", "email"], fallback: "natural"), "chat")
        XCTAssertEqual(TextRules.styleFor(app: "Notes com.apple.Notes", rules: rules, styles: ["natural", "chat"], fallback: "natural"), "natural")
        XCTAssertEqual(TextRules.styleFor(app: "Mail", rules: rules, styles: ["natural", "chat"], fallback: "gone"), "natural")
    }
    func testPolishSanity() {
        let raw = "so meet me at four actually three at the coffee place on main street tomorrow"
        XCTAssertTrue(TextRules.polishIsSane(raw: raw, polished: "Meet me at three at the coffee place on Main Street tomorrow."))
        XCTAssertFalse(TextRules.polishIsSane(raw: raw, polished: ""))
        XCTAssertFalse(TextRules.polishIsSane(raw: "what is the capital of france and why does it matter so much", polished: "Paris became the capital because medieval kings established their government there centuries before."))
        XCTAssertTrue(TextRules.polishIsSane(raw: "open corner stone and voxtrel settings on the phone again", polished: "Open Cornerstone and Voxtral settings on the phone again.", known: "Cornerstone, Voxtral"))
    }
    func testStats() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func take(_ daysAgo: Double, _ words: Int, _ app: String) -> Take {
            Take(ts: Int64((now.timeIntervalSince1970 - daysAgo * 86400) * 1000), text: "x", raw: "x", words: words, audioS: 30, sttMs: 1, polishMs: 1, app: app, style: "natural")
        }
        let s = TextRules.stats([take(0, 100, "Mail"), take(1, 50, "Notes"), take(2, 50, "Mail"), take(5, 10, "")], now: now, calendar: cal)
        XCTAssertEqual(s.totalWords, 210); XCTAssertEqual(s.todayWords, 100); XCTAssertEqual(s.streakDays, 3); XCTAssertEqual(s.weekWords, 210)
        XCTAssertEqual(s.wpm, 105); XCTAssertEqual(s.days.count, 30); XCTAssertEqual(s.days.last, 100); XCTAssertEqual(s.apps.first?.name, "Mail")
        XCTAssertEqual(s.minutesSaved, 3)
    }
}

final class MistralTests: XCTestCase {
    func api(_ key: String = "good-key") -> Mistral { Mistral(key: key, base: "https://stub.test/v1", session: StubAPI.session()) }

    func testTranscribeSendsModelLanguageBiasAndAudio() throws {
        StubAPI.reset(["/v1/audio/transcriptions": [(200, "{\"text\": \" hello world \"}")]])
        let text = try api().transcribe(wav: Mistral.wav(Data(count: 3200)), model: "voxtral-x", language: "en", bias: ["Cornerstone", "Kush\nBeaver"])
        XCTAssertEqual(text, "hello world")
        let seen = StubAPI.seen[0]
        XCTAssertEqual(seen.auth, "Bearer good-key")
        XCTAssertTrue(seen.body.contains("name=\"model\"\r\n\r\nvoxtral-x"))
        XCTAssertTrue(seen.body.contains("name=\"language\"\r\n\r\nen"))
        XCTAssertTrue(seen.body.contains("name=\"context_bias\"\r\n\r\nCornerstone"))
        XCTAssertTrue(seen.body.contains("name=\"context_bias\"\r\n\r\nKush Beaver"))
        XCTAssertTrue(seen.body.contains("filename=\"take.wav\""))
    }
    func testErrors() {
        StubAPI.reset(["/v1/audio/transcriptions": [(401, "{}")]])
        XCTAssertThrowsError(try api().transcribe(wav: Data(), model: "m", language: "")) { XCTAssertEqual(($0 as? Mistral.ApiError)?.message, "Mistral rejected the key.") }
        StubAPI.reset(["/v1/audio/transcriptions": [(0, "")]])
        XCTAssertThrowsError(try api().transcribe(wav: Data(), model: "m", language: "")) { XCTAssertTrue($0 is Mistral.NetworkError) }
        StubAPI.reset(["/v1/audio/transcriptions": [(200, "{\"usage\": {}}")]])
        XCTAssertThrowsError(try api().transcribe(wav: Data(), model: "m", language: "")) { XCTAssertEqual(($0 as? Mistral.ApiError)?.message, "Mistral sent no transcript.") }
    }
    func testPolishAcceptsOnlyTheJSONObject() throws {
        StubAPI.reset(["/v1/chat/completions": [(200, chat("{\"text\": \"Hello there.\"}"))]])
        XCTAssertEqual(try api().polish(raw: "hello there", model: "m", system: "SYSTEM", styleName: "chat", styleText: "Short.", vocabulary: "Cornerstone", before: "Earlier words"), "Hello there.")
        let body = StubAPI.seen[0].body
        XCTAssertTrue(body.contains("json_object")); XCTAssertTrue(body.contains("Vocabulary list")); XCTAssertTrue(body.contains("already_written")); XCTAssertTrue(body.contains("Earlier words"))
        StubAPI.reset(["/v1/chat/completions": [(200, chat("Sure! Here is the cleaned text: Hello."))]])
        XCTAssertEqual(try api().polish(raw: "hello", model: "m", system: "S", styleName: "chat", styleText: "", vocabulary: ""), "")
        StubAPI.reset(["/v1/chat/completions": [(200, chat("{\"text\": null}"))]])
        XCTAssertEqual(try api().polish(raw: "hello", model: "m", system: "S", styleName: "chat", styleText: "", vocabulary: ""), "")
    }
    func testInspectAccountPicksModelsAndToleratesHiddenBudget() throws {
        let models = "{\"data\":[{\"id\":\"mistral-small-latest\"},{\"id\":\"voxtral-mini-transcribe-3\"},{\"id\":\"voxtral-small-transcribe-3\"},{\"id\":\"voxtral-mini-transcribe-realtime-3\"}]}"
        StubAPI.reset(["/v1/models": [(200, models)], "/v1/billing/budget": [(403, "{}")]])
        let a = try api().inspectAccount()
        XCTAssertNil(a.vibe)
        XCTAssertEqual(a.bestOfflineSpeech(current: "nope"), "voxtral-small-transcribe-3")
        XCTAssertEqual(a.bestRealtimeSpeech(current: "nope"), "voxtral-mini-transcribe-realtime-3")
        XCTAssertTrue(a.message(selected: "x").contains("Key type cannot be verified"))
        StubAPI.reset(["/v1/models": [(200, models)], "/v1/billing/budget": [(200, "{\"vibe_budget\":{\"initial_budget\":100,\"usage_percentage\":12.5,\"reset_at\":\"2027-01-01T00:00:00Z\"}}")]])
        let b = try api().inspectAccount()
        XCTAssertEqual(b.vibe?.usedPercent, 12.5)
        XCTAssertTrue(b.message(selected: nil).contains("Vibe usage: 12.5%, resets 2027-01-01."))
    }
    func testWavHeader() {
        let w = Mistral.wav(Data(count: 100))
        XCTAssertEqual(w.count, 144); XCTAssertEqual(String(decoding: w.prefix(4), as: UTF8.self), "RIFF"); XCTAssertEqual(w[24], 0x80); XCTAssertEqual(w[25], 0x3e)
    }
}

final class PipelineTests: XCTestCase {
    func store() -> Store {
        Store(dir: FileManager.default.temporaryDirectory.appendingPathComponent("cs-test-\(UUID().uuidString)"), vault: MemoryVault("good-key"))
    }
    let api = Mistral(key: "good-key", base: "https://stub.test/v1", session: StubAPI.session())
    let second = Data(count: 32000)

    func testFullTakeWithRetryPolishAndStyle() throws {
        StubAPI.reset(["/v1/audio/transcriptions": [(503, "{}"), (0, ""), (200, "{\"text\":\"um so meet me at four actually three tomorrow at the cafe\"}")],
                       "/v1/chat/completions": [(200, chat("{\"text\":\"Meet me at three tomorrow at the cafe.\"}"))]])
        let s = store()
        let take = try Pipeline.run(store: s, pcm: second, app: "Slack com.tinyspeck.slackmacgap", api: api, waits: [0, 0])
        XCTAssertEqual(take.text, "Meet me at three tomorrow at the cafe.")
        XCTAssertEqual(take.raw, "so meet me at four actually three tomorrow at the cafe")
        XCTAssertEqual(take.style, "chat"); XCTAssertEqual(take.audioS, 1.0)
        XCTAssertEqual(StubAPI.seen.filter { $0.path.hasSuffix("transcriptions") }.count, 3)
    }
    func testAnswerInsteadOfCleanupIsRefused() throws {
        StubAPI.reset(["/v1/audio/transcriptions": [(200, "{\"text\":\"what is the capital of france and why does it matter so much\"}")],
                       "/v1/chat/completions": [(200, chat("{\"text\":\"Paris became the capital because medieval kings established their government there centuries before.\"}"))]])
        XCTAssertEqual(try Pipeline.run(store: store(), pcm: second, app: "", api: api).text, "what is the capital of france and why does it matter so much")
    }
    func testLiveTranscriptSkipsUploadAndRejectedKeyIsNotRetried() throws {
        StubAPI.reset(["/v1/chat/completions": [(500, "{}")]])
        XCTAssertEqual(try Pipeline.run(store: store(), pcm: second, app: "", api: api, live: "hello from live").text, "hello from live")
        XCTAssertTrue(StubAPI.seen.allSatisfy { !$0.path.hasSuffix("transcriptions") })
        StubAPI.reset(["/v1/audio/transcriptions": [(401, "{}")]])
        XCTAssertThrowsError(try Pipeline.run(store: store(), pcm: second, app: "", api: api, waits: [0, 0]))
        XCTAssertEqual(StubAPI.seen.count, 1)
    }
    func testTooShortAndSilent() {
        XCTAssertThrowsError(try Pipeline.run(store: store(), pcm: Data(count: 3200), app: "", api: api)) { XCTAssertTrue($0 is Pipeline.TooShort) }
        StubAPI.reset(["/v1/audio/transcriptions": [(200, "{\"text\":\" um \"}")]])
        XCTAssertThrowsError(try Pipeline.run(store: store(), pcm: second, app: "", api: api)) { XCTAssertTrue($0 is Pipeline.Silent) }
    }
    func testRewriteSelectedText() throws {
        StubAPI.reset(["/v1/chat/completions": [(200, chat("{\"text\":\"- Buy milk\\n- Call Dana\"}"))]])
        let s = store()
        let take = try Pipeline.run(store: s, pcm: second, app: "Notes", api: api, selected: "buy milk and call dana", waits: [0], live: "turn this into bullets")
        XCTAssertEqual(take.text, "- Buy milk\n- Call Dana")
        XCTAssertEqual(take.style, "rewrite")
        let body = StubAPI.seen.last?.body ?? ""
        XCTAssertTrue(body.contains("<selected_text>"))
        XCTAssertTrue(body.contains("buy milk and call dana"))
        XCTAssertTrue(body.contains("<instruction>"))
        // An empty rewrite reply must throw so the selection is not wiped.
        StubAPI.reset(["/v1/chat/completions": [(200, chat("{\"text\":\"\"}"))]])
        XCTAssertThrowsError(try Pipeline.run(store: s, pcm: second, app: "Notes", api: api, selected: "keep me", waits: [0], live: "shorter"))
    }
    func testQualityBatchFallbackForLongOrNoisyTakes() throws {
        // Short silent PCM does not trigger batch; long (26 s) or high-noise-floor PCM does.
        XCTAssertFalse(Pipeline.shouldUseBatch(pcm: second, seconds: 1.0))
        XCTAssertTrue(Pipeline.shouldUseBatch(pcm: second, seconds: 26.0))
        var noisy = Data(capacity: 32000)
        for i in 0..<16000 {
            var sample: Int16 = (i % 2 == 0) ? 3000 : -3000
            withUnsafeBytes(of: &sample) { noisy.append(contentsOf: $0) }
        }
        XCTAssertTrue(Pipeline.shouldUseBatch(pcm: noisy, seconds: 1.0))

        // Noisy take upgrades to batch transcript when batch succeeds.
        StubAPI.reset(["/v1/audio/transcriptions": [(200, "{\"text\":\"better batch transcript\"}")],
                       "/v1/chat/completions": [(500, "{}")]])
        let s = store()
        let upgraded = try Pipeline.run(store: s, pcm: noisy, app: "", api: api, waits: [0], live: "rough live text")
        XCTAssertEqual(upgraded.text, "better batch transcript")

        // If batch upload fails or returns only filler words, the live transcript is kept so nothing is lost.
        StubAPI.reset(["/v1/audio/transcriptions": [(503, "{}"), (503, "{}")],
                       "/v1/chat/completions": [(500, "{}")]])
        let keptLive = try Pipeline.run(store: s, pcm: noisy, app: "", api: api, waits: [0], live: "rough live text")
        XCTAssertEqual(keptLive.text, "rough live text")
        StubAPI.reset(["/v1/audio/transcriptions": [(200, "{\"text\":\"um\"}")],
                       "/v1/chat/completions": [(500, "{}")]])
        let keptOverFiller = try Pipeline.run(store: s, pcm: noisy, app: "", api: api, waits: [0], live: "rough live text")
        XCTAssertEqual(keptOverFiller.text, "rough live text")
    }
}

final class StoreTests: XCTestCase {
    func testSettingsHistoryAndPendingSurviveReopen() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cs-test-\(UUID().uuidString)")
        let vault = MemoryVault()
        var s = Store(dir: dir, vault: vault)
        XCTAssertTrue(s.holdToTalk); XCTAssertTrue(s.live); XCTAssertFalse(s.useNearby); XCTAssertEqual(s.hotkey, "rightOption")
        XCTAssertFalse(s.voiceIsolation); XCTAssertEqual(s.micUID, ""); XCTAssertFalse(s.hideDockIcon)
        XCTAssertTrue(s.rewriteSelected); XCTAssertTrue(s.qualityFallback)
        s.holdToTalk = false; s.language = " fr "; s.saveKey(" abc123 ")
        s.voiceIsolation = true; s.micUID = " usb-mic-1 "; s.hideDockIcon = true; s.rewriteSelected = false; s.qualityFallback = false
        let t = Take(ts: 1, text: "one", raw: "one", words: 1, audioS: 1, sttMs: 1, polishMs: 1, app: "Notes", style: "natural")
        s.addTake(t); s.addTake(Take(ts: 2, text: "two", raw: "two", words: 1, audioS: 1, sttMs: 1, polishMs: 1, app: "Notes", style: "natural"))
        s.savePending(Data([1, 2, 3]), app: "Mail", selection: "original text")
        s = Store(dir: dir, vault: vault)
        XCTAssertFalse(s.holdToTalk); XCTAssertEqual(s.language, "fr"); XCTAssertEqual(s.apiKey, "abc123")
        XCTAssertFalse(s.voiceIsolation); XCTAssertEqual(s.micUID, "usb-mic-1"); XCTAssertTrue(s.hideDockIcon)
        XCTAssertFalse(s.rewriteSelected); XCTAssertFalse(s.qualityFallback)
        XCTAssertEqual(s.history().map(\.text), ["one", "two"])
        XCTAssertEqual(s.loadPending()?.pcm, Data([1, 2, 3])); XCTAssertEqual(s.loadPending()?.app, "Mail"); XCTAssertEqual(s.loadPending()?.selection, "original text")
        s.deleteTake(t); XCTAssertEqual(s.history().map(\.text), ["two"])
        s.clearPending(); XCTAssertFalse(s.hasPending)
        s.keepHistory = false; s.addTake(t); XCTAssertEqual(s.history().count, 1)
        s.clearHistory(); XCTAssertTrue(s.history().isEmpty)
    }
}

/// Stand-in for the realtime WebSocket.
final class FakeSocket: LiveSocket {
    var sent: [[String: Any]] = []
    var cancelled = false
    var onText: (String) -> Void = { _ in }
    var onClose: () -> Void = {}
    var answerEnd: String? = "{\"type\":\"transcription.done\",\"text\":\"hello world\"}"
    func send(_ text: String) {
        let o = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
        sent.append(o)
        if o["type"] as? String == "input_audio.end", let a = answerEnd { DispatchQueue.global().async { self.onText(a) } }
    }
    func cancel() { cancelled = true }
}

final class LiveTests: XCTestCase {
    func make(_ socket: FakeSocket?, key: String = "k", partial: @escaping (String) -> Void = { _ in }) -> (Live, () -> URL?) {
        var url: URL?
        let live = Live(key: key, model: "voxtral-rt", language: "en", bias: ["Cornerstone"], connect: { u, k, onText, onClose in
            url = u; XCTAssertEqual(k, key)
            socket?.onText = onText; socket?.onClose = onClose
            return socket
        }, onPartial: partial)
        return (live, { url })
    }

    func testSessionProtocol() {
        let s = FakeSocket()
        var partials: [String] = []
        let (live, url) = make(s) { partials.append($0) }
        live.start()
        XCTAssertEqual(url()?.absoluteString, "wss://api.mistral.ai/v1/audio/transcriptions/realtime?model=voxtral-rt")
        live.send(Data(count: 5000))                       // before the session is ready: held back
        XCTAssertTrue(s.sent.isEmpty)
        s.onText("{\"type\":\"session.created\"}")
        XCTAssertEqual(s.sent[0]["type"] as? String, "session.update")
        let session = s.sent[0]["session"] as! [String: Any]
        XCTAssertEqual((session["audio_format"] as! [String: Any])["encoding"] as? String, "pcm_s16le")
        XCTAssertEqual((session["audio_format"] as! [String: Any])["sample_rate"] as? Int, 16000)
        XCTAssertEqual(session["language"] as? String, "en")
        XCTAssertEqual(session["context_bias"] as? [String], ["Cornerstone"])
        XCTAssertEqual(session["target_streaming_delay_ms"] as? Int, 480)
        XCTAssertEqual(s.sent.count, 2)                    // one whole 100 ms chunk of the 5000 bytes
        live.send(Data(count: 2000))
        XCTAssertEqual(s.sent.count, 3)
        s.onText("{\"type\":\"transcription.text.delta\",\"text\":\"hello\"}")
        s.onText("{\"type\":\"transcription.text.delta\",\"text\":\" wor\"}")
        XCTAssertEqual(partials, ["hello", "hello wor"])
        XCTAssertEqual(live.finish(timeout: 2), "hello world")
        let audio = s.sent.filter { $0["type"] as? String == "input_audio.append" }.map { Data(base64Encoded: $0["audio"] as! String)!.count }
        XCTAssertEqual(audio, [3200, 3200, 600])
        XCTAssertEqual(s.sent.last?["type"] as? String, "input_audio.end")
        XCTAssertTrue(s.cancelled)
    }
    func testDoneWithoutTextUsesTheDeltas() {
        let s = FakeSocket(); s.answerEnd = "{\"type\":\"transcription.done\"}"
        let (live, _) = make(s)
        live.start(); s.onText("{\"type\":\"session.created\"}"); s.onText("{\"type\":\"transcription.text.delta\",\"text\":\"just this\"}")
        XCTAssertEqual(live.finish(timeout: 2), "just this")
    }
    func testFailuresGiveNilSoTheFileIsSent() {
        var (live, _) = make(nil)                           // could not connect
        live.start(); XCTAssertTrue(live.failed); XCTAssertNil(live.finish(timeout: 0.1))

        let refused = FakeSocket(); (live, _) = make(refused) // closed before the session started
        live.start(); refused.onClose(); live.send(Data(count: 4000)); XCTAssertNil(live.finish(timeout: 0.1)); XCTAssertTrue(refused.sent.isEmpty)

        let errored = FakeSocket(); (live, _) = make(errored)
        live.start(); errored.onText("{\"type\":\"session.created\"}"); errored.onText("{\"type\":\"error\",\"error\":{}}")
        XCTAssertNil(live.finish(timeout: 0.1))

        let slow = FakeSocket(); slow.answerEnd = nil; (live, _) = make(slow)
        live.start(); slow.onText("{\"type\":\"session.created\"}")
        XCTAssertNil(live.finish(timeout: 0.2)); XCTAssertTrue(slow.cancelled)

        let never = FakeSocket(); (live, _) = make(never)   // session never became ready
        live.start(); XCTAssertNil(live.finish(timeout: 0.1))
    }
}

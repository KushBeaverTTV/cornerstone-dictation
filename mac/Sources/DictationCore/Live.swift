import Foundation

/// The connection a realtime session talks through. The app uses a WebSocket; tests use a stand-in.
public protocol LiveSocket: AnyObject {
    func send(_ text: String)
    func cancel()
}

/// Opens a socket to `url` with the key; `onText` gets each message, `onClose` is called when it ends for any reason.
public typealias LiveConnect = (_ url: URL, _ key: String, _ onText: @escaping (String) -> Void, _ onClose: @escaping () -> Void) -> LiveSocket?

/// One realtime transcription session: audio goes up while the user talks and words come back.
/// Any failure only marks the session failed; the caller still has the audio and sends it as a file.
public final class Live {
    public static let rate = 16000
    static let chunk = rate * 2 / 10   // about 100 ms

    private let key: String, model: String, language: String, bias: [String], base: String
    private let connect: LiveConnect
    private let onPartial: (String) -> Void
    private let lock = NSRecursiveLock()
    private var socket: LiveSocket?
    private var ready = false
    private var waiting = Data()   // audio recorded before the session was ready, or less than one chunk
    private var heard = ""
    private var final: String?
    private var isFailed = false
    private let done = DispatchSemaphore(value: 0)

    public var failed: Bool { lock.lock(); defer { lock.unlock() }; return isFailed }

    public init(key: String, model: String, language: String, bias: [String], base: String = "wss://api.mistral.ai/v1",
                connect: @escaping LiveConnect = WebSocketLine.open, onPartial: @escaping (String) -> Void = { _ in }) {
        self.key = key; self.model = model; self.language = language; self.bias = bias; self.base = base
        self.connect = connect; self.onPartial = onPartial
    }

    public func start() {
        // A model that cannot go in a URL fails the session, not the app.
        guard let q = model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(base)/audio/transcriptions/realtime?model=\(q)") else { fail(); return }
        let s = connect(url, key, { [weak self] in self?.receive($0) }, { [weak self] in self?.closed() })
        lock.lock(); socket = s; lock.unlock()
        if s == nil { fail() }
    }

    private func receive(_ text: String) {
        guard let e = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return }
        switch e["type"] as? String {
        case "session.created":
            var session: [String: Any] = ["audio_format": ["encoding": "pcm_s16le", "sample_rate": Live.rate], "target_streaming_delay_ms": 480]
            let lang = language.trimmingCharacters(in: .whitespaces)
            if !lang.isEmpty { session["language"] = lang }
            if !bias.isEmpty { session["context_bias"] = bias }
            lock.lock()
            sendJSON(["type": "session.update", "session": session])
            ready = true
            flush(all: false)
            lock.unlock()
        case "transcription.text.delta":
            lock.lock(); heard += e["text"] as? String ?? ""; let soFar = heard; lock.unlock()
            onPartial(soFar)
        case "transcription.done":
            lock.lock()
            let t = e["text"] as? String ?? ""
            final = t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? heard : t
            lock.unlock()
            done.signal()
        case "error": fail()
        default: break
        }
    }

    private func closed() {
        lock.lock(); let finished = final != nil; lock.unlock()
        if !finished { fail() }
    }

    private func fail() { lock.lock(); isFailed = true; lock.unlock(); done.signal() }

    private func sendJSON(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return }
        socket?.send(s)
    }

    /// Sends what is waiting in chunks of about 100 ms; `all` also sends a last short chunk. Call with the lock held.
    private func flush(all: Bool) {
        var at = 0
        while waiting.count - at >= Live.chunk || (all && at < waiting.count) {
            let n = min(Live.chunk, waiting.count - at)
            sendJSON(["type": "input_audio.append", "audio": waiting.subdata(in: (waiting.startIndex + at)..<(waiting.startIndex + at + n)).base64EncodedString()])
            at += n
        }
        waiting = Data(waiting.dropFirst(at))
    }

    /// The next bytes of 16 kHz mono 16-bit PCM from the microphone.
    public func send(_ pcm: Data) {
        lock.lock(); defer { lock.unlock() }
        if isFailed { return }
        waiting.append(pcm)
        if ready { flush(all: false) }
    }

    /// The audio is over: waits up to `timeout` seconds for the transcript. nil when the session failed or was too slow.
    public func finish(timeout: TimeInterval) -> String? {
        lock.lock()
        if isFailed || socket == nil || !ready { lock.unlock(); close(); return nil }
        flush(all: true)
        socket?.send("{\"type\":\"input_audio.end\"}")
        lock.unlock()
        let ok = done.wait(timeout: .now() + timeout) == .success
        lock.lock(); let text = ok && !isFailed ? final : nil; lock.unlock()
        close()
        let t = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }

    public func close() {
        lock.lock(); isFailed = true; let s = socket; lock.unlock()
        s?.cancel()
    }
}

/// The real connection: a WebSocket to Mistral.
public final class WebSocketLine: LiveSocket {
    private let task: URLSessionWebSocketTask
    private let onText: (String) -> Void, onClose: () -> Void

    public static let open: LiveConnect = { url, key, onText, onClose in
        var r = URLRequest(url: url, timeoutInterval: 8)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let line = WebSocketLine(task: URLSession.shared.webSocketTask(with: r), onText: onText, onClose: onClose)
        line.task.resume()
        line.listen()
        return line
    }

    private init(task: URLSessionWebSocketTask, onText: @escaping (String) -> Void, onClose: @escaping () -> Void) {
        self.task = task; self.onText = onText; self.onClose = onClose
    }

    private func listen() {
        task.receive { [self] result in
            switch result {
            case .success(.string(let s)): onText(s); listen()
            case .success(.data(let d)): if let s = String(data: d, encoding: .utf8) { onText(s) }; listen()
            case .success: listen()
            case .failure: onClose()
            }
        }
    }

    public func send(_ text: String) { task.send(.string(text)) { [onClose] error in if error != nil { onClose() } } }
    public func cancel() { task.cancel(with: .goingAway, reason: nil) }
}

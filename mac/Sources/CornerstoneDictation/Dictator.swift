import AppKit
import AVFoundation
import DictationCore

/// The dictation itself: shortcut, recording, realtime session, Mistral, typing, and the take kept when sending fails.
@MainActor final class Dictator: ObservableObject {
    enum State { case idle, recording, working }

    static let shared = Dictator()
    let store: Store
    let demo: Bool

    @Published var state = State.idle
    @Published var levels = [Float](repeating: 0, count: 28)
    @Published var partial = ""
    @Published var message: String?
    @Published var hasPending = false
    @Published var rewriting = false
    @Published var seconds = 0
    @Published var micAllowed = false
    @Published var typingAllowed = false
    @Published var hasKey = false
    /// Goes up whenever settings or history change, so views read them again.
    @Published var revision = 0

    private var recorder: Recorder?
    private var live: Live?
    private var job = 0
    private var resending = false
    private var startedAt = Date()
    private var lastVoiceAt = Date()
    private var spoke = false
    private var nearby: (before: String, after: String) = ("", "")
    private var selectedText = ""
    private var ticker: Timer?
    private var clearMessage: DispatchWorkItem?
    private let hotkey = Hotkey()

    private init() {
        let env = ProcessInfo.processInfo.environment
        if let home = env["CORNERSTONE_HOME"] {
            // A throwaway copy for screenshots and tests: its own folder, the key only in memory.
            demo = true
            store = Store(dir: URL(fileURLWithPath: home), vault: MemoryVault(env["CORNERSTONE_KEY"] ?? ""))
        } else {
            demo = false
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            store = Store(dir: support.appendingPathComponent("Cornerstone Dictation"), vault: KeychainVault())
        }
        hasPending = store.hasPending
        NotificationCenter.default.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.revision += 1 }
        }
    }

    var shortcut: HotkeyChoice { HotkeyChoice(rawValue: store.hotkey) ?? .rightOption }
    var hint: String { store.holdToTalk ? "Hold \(shortcut.short) and talk" : "Press \(shortcut.short), talk, press again" }

    func begin() {
        refreshAccess()
        hotkey.onDown = { [weak self] in Task { @MainActor in self?.keyDown() } }
        hotkey.onUp = { [weak self] in Task { @MainActor in self?.keyUp() } }
        hotkey.onCombo = { [weak self] in Task { @MainActor in self?.combo() } }
        hotkey.onEscape = { [weak self] in Task { @MainActor in self?.escape() } }
        applyShortcut()
        // macOS gives no signal when the user flips a permission in System Settings, so look every two seconds.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.refreshAccess() } }
        if hasPending { say("Unsent take kept.", sticky: true) }
    }

    func applyShortcut() { hotkey.choice = shortcut; hotkey.install(); revision += 1 }
    func changed() { revision += 1 }

    func refreshAccess() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let typing = Typer.trusted
        let key = !store.apiKey.isEmpty
        if typing && !typingAllowed { hotkey.install() }   // keys from other apps only arrive once access is given
        if mic != micAllowed { micAllowed = mic }
        if typing != typingAllowed { typingAllowed = typing }
        if key != hasKey { hasKey = key }
    }

    func askForMic() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in Task { @MainActor in self.refreshAccess() } }
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(url) }
    }

    // MARK: shortcut

    private func keyDown() {
        switch state {
        case .idle: hasPending ? retry() : start()
        case .recording: if !store.holdToTalk { finish() }
        case .working: break
        }
    }
    private func keyUp() { if state == .recording && store.holdToTalk { finish() } }
    /// Another key was pressed while holding the dictation key (e.g. Option+Arrow): abort quietly without touching any kept take.
    private func combo() { if state == .recording && store.holdToTalk { cancel(discardPending: false) } }
    private func escape() { if state != .idle { cancel(); say("Cancelled") } }

    /// The menu and the dashboard button: start, or stop and send.
    func toggle() {
        switch state {
        case .idle: hasPending ? retry() : start()
        case .recording: finish()
        case .working: cancel(); say("Cancelled")
        }
    }

    // MARK: one take

    func start() {
        guard state == .idle else { return }
        guard !store.apiKey.isEmpty else { say("Add your Mistral key in Settings first."); return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { askForMic(); say("Allow the microphone, then try again."); return }
        nearby = store.useNearby ? (Typer.aroundCursor() ?? ("", "")) : ("", "")
        selectedText = store.rewriteSelected ? (Typer.selectedText() ?? "") : ""
        rewriting = !selectedText.isEmpty
        partial = ""; spoke = false; seconds = 0; startedAt = Date(); lastVoiceAt = Date()
        say(nil)

        let session: Live? = !store.live ? nil : Live(
            key: store.apiKey, model: store.liveModel, language: store.language,
            bias: TextRules.biasTerms(vocabulary: store.vocabulary, replacements: store.replacements, nearby: nearby.before + " " + nearby.after + " " + selectedText),
            onPartial: { [weak self] text in Task { @MainActor in
                guard let self, self.state == .recording, self.live != nil else { return }
                self.partial = text; self.spoke = true; self.lastVoiceAt = Date()
            } })
        var r = Recorder()
        var usedFallback = false
        do {
            try r.start(
                micUID: store.micUID,
                voiceIsolation: store.voiceIsolation,
                onLevel: { [weak self] level in Task { @MainActor in self?.heard(level) } },
                onChunk: { session?.send($0) },
                onLimit: { [weak self] in Task { @MainActor in if self?.recorder === r { self?.finish() } } })
        } catch {
            // Voice processing is unsupported or broke the input chain on this Mac: record without it.
            if store.voiceIsolation {
                do {
                    let retry = Recorder()
                    try retry.start(
                        micUID: store.micUID,
                        voiceIsolation: false,
                        onLevel: { [weak self] level in Task { @MainActor in self?.heard(level) } },
                        onChunk: { session?.send($0) },
                        onLimit: { [weak self] in Task { @MainActor in if self?.recorder === retry { self?.finish() } } })
                    r = retry
                    usedFallback = true
                } catch {
                    rewriting = false; selectedText = ""
                    say("Could not start the microphone. \(error.localizedDescription)"); return
                }
            } else {
                rewriting = false; selectedText = ""
                say("Could not start the microphone. \(error.localizedDescription)"); return
            }
        }
        if usedFallback { say("Voice isolation unavailable; recording without it.") }
        session?.start()
        recorder = r; live = session; state = .recording
        if store.sounds { NSSound(named: "Tink")?.play() }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }

    private func heard(_ level: Float) {
        guard state == .recording else { return }
        levels.removeFirst(); levels.append(level)
        if level > 0.05 { spoke = true; lastVoiceAt = Date() }
    }

    private func tick() {
        guard state == .recording else { return }
        seconds = Int(Date().timeIntervalSince(startedAt))
        if !store.holdToTalk && store.autoStop && spoke && Date().timeIntervalSince(lastVoiceAt) > 2 { finish() }
    }

    func finish() {
        guard state == .recording, let r = recorder else { return }
        ticker?.invalidate(); recorder = nil
        let pcm = r.stop()
        let session = live; live = nil
        if store.sounds { NSSound(named: "Pop")?.play() }
        // The text goes to the app in front now, so that is the app it is styled for.
        let app = Self.frontApp
        if Double(pcm.count) >= Double(Live.rate) * 2 * 0.4 { store.savePending(pcm, app: app, selection: selectedText) }
        process(pcm, app: app, session: session)
    }

    /// Sends the take that could not be sent earlier, keeping its original dictation vs rewrite mode.
    func retry() {
        guard state == .idle, let kept = store.loadPending() else { return }
        let app = Self.frontApp
        nearby = store.useNearby ? (Typer.aroundCursor() ?? ("", "")) : ("", "")
        selectedText = kept.selection
        rewriting = !selectedText.isEmpty
        say(nil)
        process(kept.pcm, app: app.isEmpty ? kept.app : app, session: nil)
        resending = true
    }

    /// Re-types a previous take into the app behind Cornerstone Dictation.
    func reinsert(_ text: String) {
        let wasActive = NSApp.isActive
        if wasActive { NSApp.hide(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasActive ? 0.18 : 0.02)) {
            if Typer.insert(text, saved: true) { self.say(nil) }
            else { self.say(Typer.trusted ? "No text field in front. Copied: press ⌘V to paste." : "Copied. Press ⌘V to paste. Allow Accessibility to have it typed for you.") }
        }
    }

    private static var frontApp: String {
        let front = NSWorkspace.shared.frontmostApplication
        return [front?.localizedName, front?.bundleIdentifier].compactMap { $0 }.joined(separator: " ")
    }

    func discard() { store.clearPending(); hasPending = false; say("Discarded") }

    private func process(_ pcm: Data, app: String, session: Live?) {
        state = .working
        resending = false
        levels = [Float](repeating: 0, count: levels.count)
        job += 1
        let mine = job, store = store, around = nearby, selection = selectedText
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result<Take, Error> {
                // Under 0.4 s there is nothing to wait for; the session is just dropped.
                let words = Double(pcm.count) >= Double(Live.rate) * 2 * 0.4 ? session?.finish(timeout: 4) : { session?.close(); return nil }()
                return try Pipeline.run(store: store, pcm: pcm, app: app, nearby: around.before + " " + around.after, before: around.before, selected: selection, live: words)
            }
            Task { @MainActor in
                guard mine == self.job else { return }
                self.state = .idle; self.partial = ""; self.rewriting = false; self.selectedText = ""
                switch result {
                case .success(let take):
                    let saved = store.addTake(take)
                    if !selection.isEmpty && Typer.selectedText() != selection {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(take.text, forType: .string)
                        self.say("Selection changed. Rewrite copied: press ⌘V to paste.")
                    } else if Typer.insert(take.text, saved: saved) {
                        self.say(nil)
                    } else {
                        self.say(Typer.trusted ? "No text field in front. Copied: press ⌘V to paste." : "Copied. Press ⌘V to paste. Allow Accessibility to have it typed for you.")
                    }
                    // Only now that the text is in the field or on the clipboard is the recording no longer needed.
                    store.clearPending(); self.hasPending = false
                case .failure(let e):
                    // Nothing to send again when nothing was said.
                    if e is Pipeline.TooShort || e is Pipeline.Silent { store.clearPending() }
                    self.hasPending = store.hasPending
                    let text = e.localizedDescription
                    self.say(self.hasPending ? "\(text) Take kept." : text, sticky: self.hasPending)
                }
            }
        }
    }

    func cancel(discardPending: Bool = true) {
        job += 1
        ticker?.invalidate()
        recorder?.stop(); recorder = nil
        live?.close(); live = nil
        // Stopping a resend or a shortcut combo leaves any kept take for later; only Discard removes it.
        if discardPending && !resending { store.clearPending() }
        resending = false
        rewriting = false
        selectedText = ""
        hasPending = store.hasPending
        partial = ""; state = .idle
    }

    func say(_ text: String?, sticky: Bool = false) {
        clearMessage?.cancel()
        message = text
        guard text != nil, !sticky else { return }
        let work = DispatchWorkItem { [weak self] in self?.message = self?.hasPending == true ? "Unsent take kept." : nil }
        clearMessage = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: work)
    }
}

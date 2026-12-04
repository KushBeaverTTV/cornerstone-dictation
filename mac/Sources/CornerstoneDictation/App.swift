import SwiftUI
import AppKit
import DictationCore

@main struct CornerstoneApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var dictator = Dictator.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(dictator)
        } label: {
            Image(systemName: dictator.state == .recording ? "waveform.circle.fill" : dictator.hasPending ? "waveform.badge.exclamationmark" : "waveform")
        }
    }
}

/// The dashboard window. Kept by the app itself so it can be opened at launch, from the Dock and from the menu bar.
@MainActor final class DashboardWindow: NSObject, NSWindowDelegate {
    static let shared = DashboardWindow()
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible == true }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Cornerstone Dictation"
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentViewController = NSHostingController(rootView: Dashboard().environmentObject(Dictator.shared).frame(minWidth: 860, minHeight: 560))
            w.setContentSize(NSSize(width: 980, height: 680))
            w.center()
            w.setFrameAutosaveName("dashboard")
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applyDockPolicy() {
        let hide = Dictator.shared.store.hideDockIcon && !isVisible
        NSApp.setActivationPolicy(hide ? .accessory : .regular)
    }

    func windowWillClose(_ notification: Notification) {
        if Dictator.shared.store.hideDockIcon {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

struct MenuContent: View {
    @EnvironmentObject var dictator: Dictator
    var body: some View {
        Text(dictator.state == .recording ? (dictator.rewriting ? "Rewriting selection…" : "Listening…") : dictator.state == .working ? "Working…" : dictator.hint)
        Button(dictator.state == .recording ? "Stop and send" : dictator.state == .working ? "Cancel" : dictator.hasPending ? "Send the unsent take" : "Start dictating") { dictator.toggle() }
        if dictator.hasPending && dictator.state == .idle { Button("Discard the unsent take") { dictator.discard() } }
        Divider()
        Button("Type last dictation") {
            if let last = dictator.store.history().last { dictator.reinsert(last.text) }
        }
        Button("Copy last dictation") {
            if let last = dictator.store.history().last { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(last.text, forType: .string) }
        }
        Button("Open Dashboard") { DashboardWindow.shared.show() }
        Divider()
        Button("Quit Cornerstone Dictation") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pill: PillController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            let d = Dictator.shared
            d.begin()
            pill = PillController(d)
            Demo.apply(d)
            let ready = d.hasKey && d.micAllowed && d.typingAllowed
            if d.demo || !d.store.hideDockIcon || !ready {
                DashboardWindow.shared.show()
            } else {
                DashboardWindow.shared.applyDockPolicy()
            }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in DashboardWindow.shared.show() }
        return false
    }
    // Closing the dashboard leaves dictation running from the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Launch options used for screenshots: `--page words`, `--pill recording|working|kept`, `--seed` for sample history.
@MainActor enum Demo {
    static var page: Page {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--page"), i + 1 < args.count, let p = Page(rawValue: args[i + 1]) { return p }
        return .home
    }
    static func apply(_ d: Dictator) {
        let args = CommandLine.arguments
        guard d.demo else { return }
        if args.contains("--seed") && d.store.history().isEmpty { seed(d.store) }
        guard let i = args.firstIndex(of: "--pill"), i + 1 < args.count else { return }
        switch args[i + 1] {
        case "recording":
            d.state = .recording; d.seconds = 4
            d.partial = "Tell DeShawn the Cornerstone build is ready and I'll send"
            d.levels = (0..<d.levels.count).map { Float(0.15 + 0.75 * abs(sin(Double($0) * 0.9))) }
        case "working": d.state = .working
        case "kept": d.store.savePending(Data(count: 64000), app: "Notes"); d.hasPending = true; d.say("No connection to Mistral. Take kept.", sticky: true)
        default: break
        }
    }
    static func seed(_ store: Store) {
        let samples: [(String, String, String)] = [
            ("Running ten minutes late, save me a seat.", "Messages com.apple.MobileSMS", "chat"),
            ("Hi Dana, the invoice for November is attached. Let me know if anything looks off.", "Mail com.apple.mail", "email"),
            ("Add a retry around the upload and log the status code.", "Xcode com.apple.dt.Xcode", "code"),
            ("Pick up oat milk, coffee filters and the blue tape.", "Notes com.apple.Notes", "natural"),
            ("That works for me, Thursday at three.", "Slack com.tinyspeck.slackmacgap", "chat"),
        ]
        let now = Date().timeIntervalSince1970
        var n = 0
        for day in stride(from: 24, through: 0, by: -1) where day % 6 != 4 {
            for k in 0..<(1 + (day * 7) % 4) {
                let s = samples[n % samples.count]; n += 1
                let words = TextRules.words(s.0) * (1 + (day + k) % 5)
                store.addTake(Take(ts: Int64((now - Double(day) * 86400 - Double(k) * 1800) * 1000), text: s.0, raw: s.0.lowercased(), words: words,
                                   audioS: Double(words) / 2.6, sttMs: 380, polishMs: 420, app: s.1, style: s.2))
            }
        }
    }
}

import AppKit

/// The keys that can start dictation. Each is a modifier key on its own, so it never types anything.
enum HotkeyChoice: String, CaseIterable, Identifiable {
    case rightOption, rightCommand, rightControl, fn
    var id: String { rawValue }
    var keyCode: UInt16 { switch self { case .rightOption: 61; case .rightCommand: 54; case .rightControl: 62; case .fn: 63 } }
    /// The bit for this one physical key, so the same key on the left side being held does not hide its release.
    var flag: UInt { switch self { case .rightOption: 0x40; case .rightCommand: 0x10; case .rightControl: 0x2000; case .fn: NSEvent.ModifierFlags.function.rawValue } }
    var label: String { switch self { case .rightOption: "Right Option ⌥"; case .rightCommand: "Right Command ⌘"; case .rightControl: "Right Control ⌃"; case .fn: "Fn / Globe 🌐" } }
    var short: String { switch self { case .rightOption: "right ⌥"; case .rightCommand: "right ⌘"; case .rightControl: "right ⌃"; case .fn: "fn" } }
}

/// Watches the chosen key everywhere on the Mac. macOS only delivers keys from other apps once Accessibility is allowed.
final class Hotkey {
    var choice: HotkeyChoice = .rightOption
    var onDown: () -> Void = {}
    var onUp: () -> Void = {}
    /// Fired when another key is pressed while holding the dictation key (e.g. Option+Arrow), so hold-to-talk aborts silently.
    var onCombo: () -> Void = {}
    var onEscape: () -> Void = {}
    private var monitors: [Any] = []
    private var isDown = false
    private var aborted = false

    func install() {
        remove()
        let handle: (NSEvent) -> Void = { [weak self] e in self?.handle(e) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handle) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { handle($0); return $0 }) { monitors.append(m) }
    }

    func remove() { monitors.forEach(NSEvent.removeMonitor); monitors = []; isDown = false; aborted = false }

    private func handle(_ e: NSEvent) {
        if e.type == .keyDown {
            if e.keyCode == 53 { onEscape(); return }
            if isDown && !aborted { aborted = true; onCombo() }
            return
        }
        if e.keyCode != choice.keyCode {
            if isDown && !aborted { aborted = true; onCombo() }
            return
        }
        let down = e.modifierFlags.rawValue & choice.flag != 0
        if down == isDown { return }
        isDown = down
        if down {
            aborted = false
            onDown()
        } else {
            let wasAborted = aborted
            aborted = false
            if !wasAborted { onUp() }
        }
    }
}

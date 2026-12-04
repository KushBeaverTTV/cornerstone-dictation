import AppKit
import ApplicationServices

/// Reads the focused text field and puts text into it, in whatever app is in front.
enum Typer {
    static var trusted: Bool { AXIsProcessTrusted() }

    /// Asks macOS to show its Accessibility prompt and opens the settings pane.
    static func askForAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }

    /// The text around the cursor in the focused field: up to 1000 characters before and 250 after.
    /// nil when the app does not expose it or it is a password field.
    static func aroundCursor() -> (before: String, after: String)? {
        guard trusted else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let f = focused,
              CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let field = f as! AXUIElement
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
        if (subrole as? String) == (kAXSecureTextFieldSubrole as String) { return nil }
        var value: CFTypeRef?, selection: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXValueAttribute as CFString, &value) == .success, let text = value as? String,
              AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &selection) == .success, let s = selection,
              CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(s as! AXValue, .cfRange, &range) else { return nil }
        let ns = text as NSString
        guard range.location >= 0, range.length >= 0, range.location + range.length <= ns.length else { return nil }
        let before = ns.substring(to: range.location), after = ns.substring(from: range.location + range.length)
        return (String(before.suffix(1000)), String(after.prefix(250)))
    }

    /// The highlighted text in the focused field (up to 6,000 characters), or nil if nothing is selected, it is too long, or it is a password field.
    static func selectedText() -> String? {
        guard trusted else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let f = focused,
              CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let field = f as! AXUIElement
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
        if (subrole as? String) == (kAXSecureTextFieldSubrole as String) { return nil }
        var selected: CFTypeRef?
        if AXUIElementCopyAttributeValue(field, kAXSelectedTextAttribute as CFString, &selected) == .success,
           let s = selected as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, s.count <= 6000 { return s }
        }
        return nil
    }

    /// A space is added where the new text would otherwise run into a word next to the cursor.
    static func spaced(_ text: String, before: String, after: String) -> String {
        var t = text
        if let last = before.last, let first = t.first, !last.isWhitespace, !"([{\"'“‘/-".contains(last), !".,!?;:)]}".contains(first), !first.isWhitespace { t = " " + t }
        if let first = after.first, let last = t.last, first.isLetter || first.isNumber, !last.isWhitespace { t += " " }
        return t
    }

    /// Whether some app has a focused element to paste into.
    /// Checks for a text area specifically, so menus and buttons do not count as a paste target.
    static var hasFocus: Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return false }
        let field = f as! AXUIElement
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &role)
        let r = role as? String ?? ""
        // Editable targets: text fields/areas, search and combo boxes, and editable grid cells.
        return ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXCell"].contains(r)
    }

    /// Pastes `text` at the cursor of the front app, then puts back what was on the clipboard.
    /// false when macOS has not allowed it or nothing is focused: the text is then left on the clipboard to paste by hand.
    /// `saved` says the text is kept elsewhere (History), so the clipboard can be put back even when the paste cannot be confirmed.
    @discardableResult static func insert(_ text: String, saved kept: Bool) -> Bool {
        let around = aroundCursor()
        let final = around.map { spaced(text, before: $0.before, after: $0.after) } ?? text
        let board = NSPasteboard.general
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        board.clearContents()
        board.setString(final, forType: .string)
        guard trusted, hasFocus else { return false }
        // Without a text field to read, the paste cannot be confirmed: unless History has the text, it stays on the clipboard.
        let confirmed = around != nil || kept
        let mine = board.changeCount
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)   // V
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            // Only when nothing else was copied meanwhile.
            guard confirmed, board.changeCount == mine, !saved.isEmpty else { return }
            board.clearContents()
            board.writeObjects(saved.map { types in
                let item = NSPasteboardItem()
                for (type, data) in types { item.setData(data, forType: type) }
                return item
            })
        }
        return true
    }
}

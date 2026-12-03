import SwiftUI
import AppKit
import Combine

/// The floating pill at the bottom of the screen: waveform and live words while talking, then progress, then any message.
@MainActor final class PillController {
    private let panel: NSPanel
    private var watching: AnyCancellable?

    init(_ dictator: Dictator) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 120), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        let host = NSHostingView(rootView: PillView().environmentObject(dictator))
        host.frame = panel.contentView!.bounds
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        watching = dictator.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.update(dictator) } }
        update(dictator)
    }

    private func update(_ d: Dictator) {
        let visible = d.state != .idle || d.message != nil
        // Clicks only matter when there is a take to send again or discard; otherwise they go to the app underneath.
        panel.ignoresMouseEvents = !(d.state == .idle && d.hasPending)
        guard visible else { panel.orderOut(nil); return }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.minY + 18))
        }
        panel.orderFrontRegardless()
    }
}

struct PillView: View {
    @EnvironmentObject var d: Dictator

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                switch d.state {
                case .recording:
                    Waveform(levels: d.levels)
                    Text(d.partial.isEmpty ? String(format: "%d:%02d", d.seconds / 60, d.seconds % 60) : tail(d.partial))
                        .font(.system(size: 13, weight: .medium, design: d.partial.isEmpty ? .monospaced : .default))
                        .lineLimit(1).truncationMode(.head)
                case .working:
                    ProgressView().controlSize(.small).tint(.white)
                    Text("Writing…").font(.system(size: 13, weight: .medium))
                case .idle:
                    Image(systemName: d.hasPending ? "exclamationmark.arrow.circlepath" : "info.circle.fill").foregroundStyle(d.hasPending ? .orange : .white.opacity(0.8))
                    Text(d.message ?? "").font(.system(size: 13, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if d.hasPending {
                        Button("Send again") { d.retry() }.buttonStyle(PillButton(filled: true))
                        Button("Discard") { d.discard() }.buttonStyle(PillButton(filled: false))
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 11)
            .frame(maxWidth: 600)
            .fixedSize(horizontal: true, vertical: false)
            .background(Capsule().fill(Color(white: 0.07).opacity(0.94)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            .padding(.bottom, 14)
            .animation(.spring(duration: 0.3), value: d.state)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tail(_ s: String) -> String { s.count > 64 ? "…" + s.suffix(64).drop { $0 != " " }.trimmingCharacters(in: .whitespaces) : s }
}

struct PillButton: ButtonStyle {
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 11).padding(.vertical, 5)
            .foregroundStyle(filled ? .black : .white)
            .background(Capsule().fill(filled ? Color.white : Color.white.opacity(0.16)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct Waveform: View {
    let levels: [Float]
    var bars = 14
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(Array(levels.suffix(bars).enumerated()), id: \.offset) { _, level in
                Capsule().fill(.white).frame(width: 3, height: 4 + CGFloat(level) * 20)
            }
        }
        .frame(height: 24)
        .animation(.linear(duration: 0.08), value: levels)
    }
}

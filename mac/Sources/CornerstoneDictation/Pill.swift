import SwiftUI
import AppKit
import Combine

/// The floating pill at the bottom of the screen: waveform and live words while talking, then progress, then any message.
@MainActor final class PillController {
    private let panel: NSPanel
    private var watching: AnyCancellable?

    init(_ dictator: Dictator) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 76), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
        // Allow hovering/clicking Stop or Cancel while active, or Send again / Discard on a kept take.
        panel.ignoresMouseEvents = !(d.state != .idle || (d.state == .idle && d.hasPending))
        guard visible else { panel.orderOut(nil); return }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.minY + 14))
        }
        panel.orderFrontRegardless()
    }
}

struct PillView: View {
    @EnvironmentObject var d: Dictator
    @State private var hovering = false

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                switch d.state {
                case .recording:
                    if d.rewriting {
                        Image(systemName: "wand.and.stars").foregroundStyle(.yellow).font(.system(size: 13, weight: .semibold))
                    }
                    Waveform(levels: d.levels)
                    Text(d.partial.isEmpty ? (d.rewriting ? "Say how to rewrite…" : String(format: "%d:%02d", d.seconds / 60, d.seconds % 60)) : tail(d.partial))
                        .font(.system(size: 13, weight: .medium, design: (d.partial.isEmpty && !d.rewriting) ? .monospaced : .default))
                        .lineLimit(1).truncationMode(.head)
                    if hovering {
                        Button { d.finish() } label: { Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold)) }
                            .buttonStyle(PillIconButton(filled: true)).help("Stop and send")
                        Button { d.cancel(); d.say("Cancelled") } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                            .buttonStyle(PillIconButton(filled: false)).help("Cancel (Esc)")
                    }
                case .working:
                    ProgressView().controlSize(.small).tint(.accentColor)
                    Text(d.rewriting ? "Rewriting…" : "Writing…").font(.system(size: 13, weight: .medium))
                    if hovering {
                        Button { d.cancel(); d.say("Cancelled") } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                            .buttonStyle(PillIconButton(filled: false)).help("Cancel (Esc)")
                    }
                case .idle:
                    Image(systemName: d.hasPending ? "exclamationmark.arrow.circlepath" : "info.circle.fill").foregroundStyle(d.hasPending ? .orange : Color.secondary)
                    Text(d.message ?? "").font(.system(size: 13, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if d.hasPending {
                        Button("Send again") { d.retry() }.buttonStyle(PillButton(filled: true))
                        Button("Discard") { d.discard() }.buttonStyle(PillButton(filled: false))
                    }
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18).padding(.vertical, 11)
            .frame(maxWidth: 600)
            .fixedSize(horizontal: true, vertical: false)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            .padding(.bottom, 12)
            .onHover { hovering = $0 }
            .animation(.spring(duration: 0.25), value: d.state)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tail(_ s: String) -> String { s.count > 64 ? "…" + s.suffix(64).drop { $0 != " " }.trimmingCharacters(in: .whitespaces) : s }
}

struct PillIconButton: ButtonStyle {
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 22, height: 22)
            .foregroundStyle(filled ? Color.white : Color.primary)
            .background(Circle().fill(filled ? Color.accentColor : Color.primary.opacity(0.12)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct PillButton: ButtonStyle {
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 11).padding(.vertical, 5)
            .foregroundStyle(filled ? Color.white : Color.primary)
            .background(Capsule().fill(filled ? Color.accentColor : Color.primary.opacity(0.12)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct Waveform: View {
    let levels: [Float]
    var bars = 14
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(Array(levels.suffix(bars).enumerated()), id: \.offset) { _, level in
                Capsule().fill(Color.accentColor).frame(width: 3, height: 4 + CGFloat(level) * 20)
            }
        }
        .frame(height: 24)
        .animation(.linear(duration: 0.08), value: levels)
    }
}

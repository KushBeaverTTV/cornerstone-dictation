import SwiftUI
import Charts
import ServiceManagement
import DictationCore

enum Page: String, CaseIterable, Identifiable {
    case home, history, words, styles, settings
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String { switch self { case .home: "house"; case .history: "clock.arrow.circlepath"; case .words: "character.book.closed"; case .styles: "paintbrush"; case .settings: "gearshape" } }
}

struct Dashboard: View {
    @EnvironmentObject var d: Dictator
    @State private var page: Page? = Demo.page

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { p in Label(p.title, systemImage: p.icon).tag(p) }
                .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
                .safeAreaInset(edge: .bottom) { StatusChip().padding(12) }
        } detail: {
            Group {
                switch page ?? .home {
                case .home: HomePage(go: { page = $0 })
                case .history: HistoryPage()
                case .words: WordsPage()
                case .styles: StylesPage()
                case .settings: SettingsPage()
                }
            }
            .navigationTitle((page ?? .home).title)
        }
    }
}

struct StatusChip: View {
    @EnvironmentObject var d: Dictator
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(d.state == .recording ? .red : d.state == .working ? .orange : ready ? .green : .secondary).frame(width: 8, height: 8)
            Text(d.state == .recording ? "Listening" : d.state == .working ? "Writing" : ready ? "Ready" : "Setup needed").font(.callout)
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
    private var ready: Bool { d.hasKey && d.micAllowed && d.typingAllowed }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

struct PageScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) { content }.padding(24).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity) }
    }
}

// MARK: Home

struct HomePage: View {
    @EnvironmentObject var d: Dictator
    let go: (Page) -> Void

    var body: some View {
        let _ = d.revision
        let stats = TextRules.stats(d.store.history())
        PageScroll {
            hero
            if !(d.hasKey && d.micAllowed && d.typingAllowed) { setup }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                Stat("Words", stats.totalWords.formatted(), "text.word.spacing")
                Stat("Today", stats.todayWords.formatted(), "sun.max")
                Stat("Streak", "\(stats.streakDays) day\(stats.streakDays == 1 ? "" : "s")", "flame")
                Stat("Time saved", "\(stats.minutesSaved) min", "hourglass")
            }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack { Text("Last 30 days").font(.headline); Spacer(); Text("\(stats.wpm) words a minute · \(stats.dictations) dictations").foregroundStyle(.secondary).font(.callout) }
                    Chart(Array(stats.days.enumerated()), id: \.offset) { i, words in
                        BarMark(x: .value("Day", String(i)), y: .value("Words", words))
                            .foregroundStyle(LinearGradient(colors: [.accentColor, .accentColor.opacity(0.45)], startPoint: .top, endPoint: .bottom))
                            .cornerRadius(3)
                    }
                    .chartXScale(domain: (0..<30).map(String.init))
                    .chartXAxis(.hidden)
                    .frame(height: 150)
                    HStack { Text("30 days ago"); Spacer(); Text("today") }.font(.caption).foregroundStyle(.secondary)
                }
            }
            if !stats.apps.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Where you dictate").font(.headline)
                        ForEach(stats.apps, id: \.name) { app in
                            HStack {
                                Text(appName(app.name)).frame(width: 150, alignment: .leading)
                                GeometryReader { g in
                                    Capsule().fill(Color.accentColor.opacity(0.75)).frame(width: max(6, g.size.width * CGFloat(app.words) / CGFloat(max(1, stats.apps[0].words))))
                                }.frame(height: 8)
                                Text(app.words.formatted()).foregroundStyle(.secondary).monospacedDigit().frame(width: 70, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
    }

    private var hero: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().fill(LinearGradient(colors: [.accentColor, .accentColor.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: d.state == .recording ? "waveform" : "mic.fill").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                    .symbolEffect(.variableColor.iterative, isActive: d.state == .recording)
            }
            .frame(width: 64, height: 64).shadow(color: .accentColor.opacity(0.35), radius: 12, y: 5)
            VStack(alignment: .leading, spacing: 4) {
                Text(d.state == .recording ? "Listening…" : d.hint).font(.title2.weight(.semibold))
                Text("Your words are typed into whatever app is in front. Esc cancels.").foregroundStyle(.secondary)
            }
            Spacer()
            Button(d.state == .recording ? "Stop" : d.state == .working ? "Cancel" : "Try it") { d.toggle() }.controlSize(.large).buttonStyle(.borderedProminent)
        }
        .padding(22)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }

    private var setup: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Finish setup").font(.headline)
                Step(done: d.hasKey, title: "Add your Mistral key", detail: "The Vibe plan key, pasted once in Settings.", action: "Open Settings") { go(.settings) }
                Step(done: d.micAllowed, title: "Allow the microphone", detail: "So the app can hear you while you hold the key.", action: "Allow") { d.askForMic() }
                Step(done: d.typingAllowed, title: "Allow Accessibility", detail: "In System Settings → Privacy & Security → Accessibility, switch Cornerstone Dictation on. If it is already listed but off, remove it with − and add it again. macOS resets this after every update.", action: "Open System Settings") { Typer.askForAccess() }
            }
        }
    }

    private func appName(_ s: String) -> String { s.split(separator: " ").dropLast(s.contains(".") ? 1 : 0).joined(separator: " ").isEmpty ? s : s.split(separator: " ").dropLast(s.contains(".") ? 1 : 0).joined(separator: " ") }
}

struct Stat: View {
    let title: String, value: String, icon: String
    init(_ title: String, _ value: String, _ icon: String) { self.title = title; self.value = value; self.icon = icon }
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label(title, systemImage: icon).font(.callout).foregroundStyle(.secondary)
                Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).contentTransition(.numericText())
            }
        }
    }
}

struct Step: View {
    let done: Bool, title: String, detail: String, action: String
    let run: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(done ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) { Text(title).fontWeight(.medium); Text(detail).font(.callout).foregroundStyle(.secondary) }
            Spacer()
            if !done { Button(action, action: run) }
        }
    }
}

// MARK: History

struct HistoryPage: View {
    @EnvironmentObject var d: Dictator
    @State private var search = ""
    @State private var confirmClear = false

    var body: some View {
        let _ = d.revision
        let all = d.store.history().reversed()
        let takes = search.isEmpty ? Array(all) : all.filter { $0.text.localizedCaseInsensitiveContains(search) || $0.app.localizedCaseInsensitiveContains(search) }
        Group {
            if takes.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Nothing dictated yet" : "No matches", systemImage: "waveform", description: Text(search.isEmpty ? d.hint : "Try other words."))
            } else {
                PageScroll { ForEach(takes) { TakeRow(take: $0) } }
            }
        }
        .searchable(text: $search, prompt: "Search dictations")
        .toolbar {
            Button("Clear All", systemImage: "trash") { confirmClear = true }.disabled(all.isEmpty)
                .confirmationDialog("Delete every dictation in History?", isPresented: $confirmClear) { Button("Delete All", role: .destructive) { d.store.clearHistory() } }
        }
    }
}

struct TakeRow: View {
    @EnvironmentObject var d: Dictator
    let take: Take
    @State private var showRaw = false
    @State private var copied = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text(take.text).textSelection(.enabled)
                if showRaw { Text(take.raw).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
                HStack(spacing: 10) {
                    Text(Date(timeIntervalSince1970: Double(take.ts) / 1000).formatted(date: .abbreviated, time: .shortened))
                    if !take.app.isEmpty { Text(take.app.split(separator: " ").first.map(String.init) ?? take.app) }
                    Text(take.style)
                    Text("\(take.words) words")
                    Spacer()
                    Button(showRaw ? "Hide heard" : "As heard") { showRaw.toggle() }.buttonStyle(.link)
                    Button("Type again", systemImage: "text.insert") { d.reinsert(take.text) }.buttonStyle(.link)
                    Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(take.text, forType: .string)
                        copied = true; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }.buttonStyle(.link)
                    Button("Delete", systemImage: "trash") { d.store.deleteTake(take) }.buttonStyle(.link).foregroundStyle(.red)
                }
                .font(.caption).foregroundStyle(.secondary).labelStyle(.titleOnly)
            }
        }
    }
}

// MARK: Words and Styles

/// A text box that saves as you type.
struct SavedEditor: View {
    let title: String, help: String
    let read: () -> String
    let write: (String) -> Void
    var height: CGFloat = 150
    @State private var text = ""
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                Text(help).font(.callout).foregroundStyle(.secondary)
                TextEditor(text: $text).font(.system(.body, design: .monospaced)).scrollContentBackground(.hidden)
                    .padding(8).frame(height: height)
                    .background(.background, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
            }
        }
        .onAppear { text = read() }
        .onChange(of: text) { _, new in if new != read() { write(new) } }
    }
}

struct WordsPage: View {
    @EnvironmentObject var d: Dictator
    var body: some View {
        PageScroll {
            SavedEditor(title: "Dictionary", help: "Names and terms to spell your way, separated by commas. They are given to the speech model and to cleanup.",
                        read: { d.store.vocabulary }, write: { d.store.vocabulary = $0 })
            SavedEditor(title: "Corrections", help: "One per line: what it types => what it should be.", read: { d.store.replacements }, write: { d.store.replacements = $0 })
            SavedEditor(title: "Snippets", help: "One per line: what you say => what gets typed. \\n makes a line break.", read: { d.store.snippets }, write: { d.store.snippets = $0 })
        }
    }
}

struct StylesPage: View {
    @EnvironmentObject var d: Dictator
    @State private var fallback = ""
    var body: some View {
        let _ = d.revision
        PageScroll {
            Card {
                Picker("Style when no app rule matches", selection: $fallback) { ForEach(d.store.styles.map { $0.0 }, id: \.self) { Text($0).tag($0) } }
                    .onAppear { fallback = d.store.defaultStyle }
                    .onChange(of: fallback) { _, new in if !new.isEmpty && new != d.store.defaultStyle { d.store.defaultStyle = new } }
            }
            SavedEditor(title: "Styles", help: "One per line: name => how the cleanup should write.", read: { d.store.stylesText }, write: { d.store.stylesText = $0; d.changed() })
            SavedEditor(title: "App rules", help: "One per line: words in the app's name => style. The first line that matches the app in front wins.",
                        read: { d.store.appRulesText }, write: { d.store.appRulesText = $0 })
            SavedEditor(title: "Cleanup instructions", help: "What the cleanup model is told for every take.", read: { d.store.polishSystem }, write: { d.store.polishSystem = $0 }, height: 220)
        }
    }
}

// MARK: Settings

struct SettingsPage: View {
    @EnvironmentObject var d: Dictator
    @State private var key = ""
    @State private var keyMessage = ""
    @State private var keyOK = true
    @State private var testing = false
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var mics: [AudioInputDevice] = []

    private func flag(_ get: @escaping (Store) -> Bool, _ set: @escaping (Store, Bool) -> Void) -> Binding<Bool> {
        Binding(get: { get(d.store) }, set: { set(d.store, $0); d.changed() })
    }
    private func text(_ get: @escaping (Store) -> String, _ set: @escaping (Store, String) -> Void) -> Binding<String> {
        Binding(get: { get(d.store) }, set: { set(d.store, $0); d.changed() })
    }

    var body: some View {
        let _ = d.revision
        Form {
            Section {
                let saved = d.store.apiKey
                LabeledContent("Saved key") { Text(saved.isEmpty ? "None" : "Ends in \(saved.suffix(4))").foregroundStyle(.secondary) }
                SecureField("Vibe plan key", text: $key, prompt: Text("Paste the key"))
                HStack {
                    Button("Save") { save() }.disabled(key.isEmpty).buttonStyle(.borderedProminent)
                    Button(testing ? "Testing…" : "Test") { test() }.disabled(saved.isEmpty || testing)
                    Button("Remove", role: .destructive) { d.store.saveKey(""); keyOK = true; keyMessage = "Key removed."; d.refreshAccess(); d.changed() }.disabled(saved.isEmpty)
                }
                if !keyMessage.isEmpty { Text(keyMessage).font(.callout).foregroundStyle(keyOK ? Color.secondary : Color.red).textSelection(.enabled) }
            } header: { Text("Mistral") } footer: {
                Text("Create the key in Mistral under Code, Vibe Code CLI, so usage counts against your Vibe plan. Mistral does not tell an app which kind of key it has, so check that in Mistral. The key is kept in this Mac's Keychain, and the app never switches to another key.").frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
            Section("Shortcut") {
                Picker("Key", selection: Binding(get: { d.shortcut }, set: { d.store.hotkey = $0.rawValue; d.applyShortcut() })) {
                    ForEach(HotkeyChoice.allCases) { Text($0.label).tag($0) }
                }
                Picker("How", selection: flag({ $0.holdToTalk }, { $0.holdToTalk = $1 })) {
                    Text("Hold to talk").tag(true); Text("Press to start, press to stop").tag(false)
                }
                Toggle("Send when I stop talking", isOn: flag({ $0.autoStop }, { $0.autoStop = $1 })).disabled(d.store.holdToTalk)
                Toggle("Play sounds", isOn: flag({ $0.sounds }, { $0.sounds = $1 }))
                Toggle("Hide Dock icon when closed", isOn: Binding(get: { d.store.hideDockIcon }, set: { d.store.hideDockIcon = $0; DashboardWindow.shared.applyDockPolicy(); d.changed() }))
                Toggle("Open at login", isOn: Binding(get: { atLogin }, set: { on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; atLogin = on }
                    catch { keyOK = false; keyMessage = "Could not change Open at login: \(error.localizedDescription)" }
                }))
            }
            Section("Audio") {
                Picker("Microphone", selection: text({ $0.micUID }, { $0.micUID = $1 })) {
                    Text("System Default").tag("")
                    if !d.store.micUID.isEmpty && !mics.contains(where: { $0.uid == d.store.micUID }) {
                        Text("Disconnected microphone (using default)").tag(d.store.micUID)
                    }
                    ForEach(mics) { Text($0.name).tag($0.uid) }
                }
                Toggle("Voice isolation (reduce background noise)", isOn: flag({ $0.voiceIsolation }, { $0.voiceIsolation = $1 }))
            }
            Section("Dictation") {
                Toggle("Live transcription", isOn: flag({ $0.live }, { $0.live = $1 }))
                Toggle("Use file model for long or noisy takes", isOn: flag({ $0.qualityFallback }, { $0.qualityFallback = $1 })).disabled(!d.store.live)
                Toggle("Rewrite highlighted text when selected", isOn: flag({ $0.rewriteSelected }, { $0.rewriteSelected = $1 }))
                Toggle("Clean up with Mistral", isOn: flag({ $0.polish }, { $0.polish = $1 }))
                Toggle("Remove um and uh", isOn: flag({ $0.fillers }, { $0.fillers = $1 }))
                Toggle("\"New line\" and \"new paragraph\" make breaks", isOn: flag({ $0.spokenBreaks }, { $0.spokenBreaks = $1 }))
                Toggle("Use the text around the cursor", isOn: flag({ $0.useNearby }, { $0.useNearby = $1 }))
                Toggle("Keep history", isOn: flag({ $0.keepHistory }, { $0.keepHistory = $1 }))
            }
            Section {
                TextField("Language", text: text({ $0.language }, { $0.language = $1 }), prompt: Text("en, or empty to detect"))
                TextField("Live speech model", text: text({ $0.liveModel }, { $0.liveModel = $1 }))
                TextField("File speech model", text: text({ $0.sttModel }, { $0.sttModel = $1 }))
                TextField("Cleanup model", text: text({ $0.polishModel }, { $0.polishModel = $1 }))
            } header: { Text("Models") } footer: { Text("Test picks the speech models your key offers. Text around the cursor (up to 1,250 characters) is only sent to Mistral when that switch is on, never from password fields, and is not kept in History.") }
        }
        .formStyle(.grouped)
        .onAppear { mics = Recorder.inputDevices() }
    }

    private func save() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, k.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }) else { keyOK = false; keyMessage = "That does not look like an API key."; return }
        keyOK = d.store.saveKey(k)
        keyMessage = keyOK ? "Key saved." : "The Keychain refused to store the key."
        if keyOK { key = "" }
        d.refreshAccess(); d.changed()
    }

    private func test() {
        testing = true; keyMessage = ""
        let store = d.store
        DispatchQueue.global().async {
            let result = Result { try Mistral(key: store.apiKey).inspectAccount() }
            DispatchQueue.main.async {
                testing = false
                switch result {
                case .success(let account):
                    let offline = account.bestOfflineSpeech(current: store.sttModel)
                    if let offline { store.sttModel = offline }
                    if let rt = account.bestRealtimeSpeech(current: store.liveModel) { store.liveModel = rt }
                    keyOK = true; keyMessage = account.message(selected: offline); d.changed()
                case .failure(let e): keyOK = false; keyMessage = e.localizedDescription
                }
            }
        }
    }
}

import AppKit
import HindolaCore
import HindolaEngine
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
            WidthsTab().tabItem { Label("Widths", systemImage: "rectangle.split.3x1") }
            AppsTab().tabItem { Label("Apps", systemImage: "app.badge") }
            ShortcutsTab().tabItem { Label("Shortcuts", systemImage: "keyboard") }
            ProjectsTab().tabItem { Label("Projects", systemImage: "square.stack.3d.up") }
            LicenseTab().tabItem { Label("About", systemImage: "info.circle") }
        }
        .padding(16)
        .frame(width: 640, height: 520)
    }
}

private struct GeneralTab: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Toggle("Launch at login", isOn: Binding(get: { store.launchAtLogin }, set: { store.launchAtLogin = $0 }))
            Toggle("Restore the strip after a restart", isOn: $store.settings.restoreSession)
            Toggle("Loop the strip: past the last window comes the first", isOn: $store.settings.layout.loop)
            Picker("Scrolling", selection: $store.settings.layout.centering) {
                Text("Just enough to show the window").tag(Centering.never)
                Text("Centre when the window is off screen").tag(Centering.onOverflow)
                Text("Always centre the focused window").tag(Centering.always)
            }
            Picker("When you switch to an app", selection: $store.settings.appSwitch) {
                Text("Bring its window next to the current one").tag(AppSwitch.bringNext)
                Text("Scroll to where it is").tag(AppSwitch.scrollTo)
            }
            LabeledContent("Gap between windows") {
                Slider(value: $store.settings.layout.gap, in: 0...40, step: 2)
                Text("\(Int(store.settings.layout.gap)) pt").monospacedDigit().frame(width: 44)
            }
            LabeledContent("Off-screen edge peek") {
                Slider(value: $store.settings.layout.peek, in: 1...max(LayoutOptions.peekFloor, store.settings.layout.gap), step: 1)
                Text("\(Int(store.settings.layout.peek)) pt").monospacedDigit().frame(width: 44)
            }
            Section("Motion") {
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    Text("Reduce Motion is on in Accessibility settings, so windows move without gliding or coasting.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Glide windows into place", isOn: $store.settings.animate)
                if store.settings.animate {
                    LabeledContent("Glide time") {
                        Slider(value: $store.settings.animationDuration, in: 0.1...0.5, step: 0.02)
                        Text("\(Int(store.settings.animationDuration * 1000)) ms").monospacedDigit().frame(width: 60)
                    }
                }
                Toggle("Swipe sideways on a title bar to scroll the strip", isOn: $store.settings.titleBarSwipe)
                LabeledContent("Scroll speed") {
                    Slider(value: $store.settings.scrollSpeed, in: 0.5...3, step: 0.1)
                    Text(String(format: "%.1f×", store.settings.scrollSpeed)).monospacedDigit().frame(width: 60)
                }
                LabeledContent("Coast after a swipe") {
                    Slider(value: $store.settings.coast, in: 0...0.8, step: 0.05)
                    Text(store.settings.coast == 0 ? "off" : String(format: "%.2f s", store.settings.coast))
                        .monospacedDigit().frame(width: 60)
                }
            }
            Toggle("Window previews in the overview (needs Screen Recording)", isOn: Binding(
                get: { store.settings.windowPreviews },
                set: { on in
                    store.settings.windowPreviews = on
                    if on, !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
                }))
            Toggle("Focus border", isOn: $store.settings.focusBorder)
            Toggle("Show where you are on the strip", isOn: $store.settings.stripIndicator)
            if store.settings.focusBorder {
                LabeledContent("Border width") {
                    Slider(value: $store.settings.borderWidth, in: 1...8, step: 1)
                    Text("\(Int(store.settings.borderWidth)) pt").monospacedDigit().frame(width: 44)
                }
            }
            LabeledContent("Scroll the strip with") {
                if store.settings.scrollWithHindolaKey {
                    Text("the Hindola key (\(store.settings.hindolaKey.symbols)), set in Shortcuts")
                } else {
                    ModifierPicker(modifiers: $store.settings.scrollModifiers)
                }
                Text("+ scroll wheel or two fingers").foregroundStyle(.secondary)
            }
            Toggle("Let other apps and the hindola command control Hindola (hindola:// links)", isOn: $store.settings.allowURLControl)
            Section("Displays") {
                ForEach(NSScreen.screens, id: \.localizedName) { screen in
                    Toggle("Manage \(screen.localizedName)", isOn: Binding(
                        get: { !store.settings.disabledDisplays.contains(screen.localizedName) },
                        set: { on in
                            store.settings.disabledDisplays.removeAll { $0 == screen.localizedName }
                            if !on { store.settings.disabledDisplays.append(screen.localizedName) }
                        }))
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ModifierPicker: View {
    @Binding var modifiers: Modifiers
    /// Shift is left out where it would clash with the Shift variants.
    var allowShift = true

    var body: some View {
        HStack(spacing: 4) {
            toggle("⌃", .control)
            toggle("⌥", .option)
            if allowShift { toggle("⇧", .shift) }
            toggle("⌘", .command)
        }
    }

    private func toggle(_ symbol: String, _ m: Modifiers) -> some View {
        Toggle(symbol, isOn: Binding(get: { modifiers.contains(m) }, set: { on in
            if on { modifiers.insert(m) } else { modifiers.remove(m) }
        }))
        .toggleStyle(.button)
    }
}

private struct WidthsTab: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Text("Each kind of display gets its own widths, so a new window takes half a laptop screen but a third of an ultrawide. Widths are percentages of the screen.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(DisplayClass.allCases, id: \.self) { kind in
                Section(kind.label) {
                    PercentList(title: "Cycle through", values: Binding(
                        get: { store.settings.profile(for: kind).presets },
                        set: { store.settings.widths[kind.rawValue, default: store.settings.profile(for: kind)].presets = $0 }))
                    PercentField(title: "New windows", value: Binding(
                        get: { store.settings.profile(for: kind).initial },
                        set: { store.settings.widths[kind.rawValue, default: store.settings.profile(for: kind)].initial = $0 }))
                }
            }
            Section {
                ForEach(NSScreen.screens, id: \.localizedName) { screen in
                    let kind = DisplayClass.classify(width: screen.visibleFrame.width, height: screen.visibleFrame.height)
                    LabeledContent(screen.localizedName, value: "\(Int(screen.visibleFrame.width)) pt: \(kind.rawValue)")
                }
            } header: { Text("Connected displays") }
        }
        .formStyle(.grouped)
    }
}

private struct PercentList: View {
    let title: String
    @Binding var values: [Double]
    @State private var text = ""

    var body: some View {
        LabeledContent(title) {
            TextField("33, 50, 67", text: $text)
                .onSubmit(commit)
                .onAppear { text = values.map { String(Int(($0 * 100).rounded())) }.joined(separator: ", ") }
                .frame(width: 200)
        }
    }

    private func commit() {
        let parsed = text.split { ",; ".contains($0) }.compactMap { Double($0) }.filter { $0 > 5 && $0 <= 100 }
        if !parsed.isEmpty { values = parsed.map { $0 / 100 } }
        text = values.map { String(Int(($0 * 100).rounded())) }.joined(separator: ", ")
    }
}

private struct PercentField: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        LabeledContent(title) {
            Stepper("\(Int((value * 100).rounded()))%", value: Binding(
                get: { (value * 100).rounded() },
                set: { value = min(max($0, 10), 100) / 100 }), in: 10...100, step: 5)
        }
    }
}

private struct AppsTab: View {
    @EnvironmentObject var store: Store
    @State private var adding = ""

    var running: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .filter { app in !store.settings.rules.contains { $0.bundleID == app.bundleIdentifier } }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Floating apps keep their own windows. A fixed width applies to new windows of that app. Stacked apps open new windows in the column of the one you were in. Windows whose title contains a float title (comma separated) float.")
                .foregroundStyle(.secondary)
            Table($store.settings.rules) {
                TableColumn("App") { $rule in Text(rule.name) }
                TableColumn("Float") { $rule in Toggle("", isOn: $rule.float).labelsHidden() }.width(40)
                TableColumn("Stack") { $rule in Toggle("", isOn: $rule.stack).labelsHidden().disabled(rule.float) }.width(40)
                TableColumn("Float titles") { $rule in TitlesField(titles: $rule.floatTitles).disabled(rule.float) }
                TableColumn("New window width") { $rule in
                    Picker("", selection: Binding(get: { rule.width ?? 0 }, set: { rule.width = $0 == 0 ? nil : $0 })) {
                        Text("Display default").tag(0.0)
                        ForEach([0.25, 1.0 / 3, 0.5, 2.0 / 3, 0.75, 1.0], id: \.self) { w in
                            Text("\(Int((w * 100).rounded()))%").tag(w)
                        }
                    }
                    .labelsHidden().disabled(rule.float)
                }
                TableColumn("") { $rule in
                    Button(role: .destructive) {
                        store.settings.rules.removeAll { $0.bundleID == rule.bundleID }
                    } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }.width(30)
            }
            HStack {
                Picker("Add a running app", selection: $adding) {
                    Text("Choose…").tag("")
                    ForEach(running, id: \.bundleIdentifier) { app in
                        Text(app.localizedName ?? app.bundleIdentifier!).tag(app.bundleIdentifier!)
                    }
                }
                Button("Add") {
                    guard let app = running.first(where: { $0.bundleIdentifier == adding }) else { return }
                    store.settings.rules.append(AppRule(bundleID: adding, name: app.localizedName ?? adding))
                    adding = ""
                }
                .disabled(adding.isEmpty)
            }
        }
    }
}

/// Float titles as one comma-separated line, saved when you press Return
/// or leave the field (saving on every key would eat the comma you just typed).
private struct TitlesField: View {
    @Binding var titles: [String]
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text("e.g. Meeting"))
            .labelsHidden()
            .focused($editing)
            .onAppear { text = titles.joined(separator: ", ") }
            .onSubmit(save)
            .onChange(of: editing) { now in if !now { save() } }
            .onDisappear(perform: save)
    }

    private func save() {
        let list = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if list != titles { titles = list }
    }
}

private struct ShortcutsTab: View {
    @EnvironmentObject var store: Store
    /// Set after a new Hindola key was applied and something meets it.
    @State private var review: KeyReview?
    @State private var choosingCustom = false
    @State private var draft: Modifiers = HindolaKey.standard

    struct KeyReview {
        var previous: Preferences
        var shadows: [HindolaKey.Clash]
        var refused: [KeyCombo]
    }

    private static let groups = ["Focus", "Move", "Size and mode", "Hindola", "Settings"]

    private var presetIndex: Int? { HindolaKey.presets.firstIndex { $0.modifiers == store.settings.hindolaKey } }

    var body: some View {
        VStack(alignment: .leading) {
            hindolaKeyBar
            if let review { reviewBanner(review) }
            if !Hotkeys.shared.failed.isEmpty, review == nil {
                Label("Taken by another app, so they do nothing: \(Hotkeys.shared.failed.map(KeyNames.name).joined(separator: ", ")). Give those actions other shortcuts, or change the other app's.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            List {
                ForEach(Self.groups, id: \.self) { group in
                    Section(group) {
                        if group == "Settings" {
                            Text("Each of these changes a Settings option when you press its shortcut and shows what it is now. None has a shortcut until you give it one.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(Action.all.filter { $0.group == group }, id: \.id) { action in
                            HStack {
                                Text(action.title)
                                Spacer()
                                ShortcutRecorder(combos: Binding(
                                    get: { store.settings.combos(for: action) },
                                    set: { store.settings.record($0, for: action) }))
                            }
                        }
                    }
                }
            }
            HStack {
                Text("Click a shortcut to change it; a shortcut you set stays when the Hindola key changes. Shortcuts use key positions, so they stay put on any keyboard layout.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Restore defaults") {
                    store.settings.restoreDefaultBindings()
                    review = nil
                }
            }
        }
    }

    // MARK: The Hindola key

    private var hindolaKeyBar: some View {
        let settings = store.settings
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Hindola key", selection: Binding(
                    get: { choosingCustom || presetIndex == nil ? -1 : presetIndex! },
                    set: { i in
                        if i < 0 {
                            draft = settings.hindolaKey
                            choosingCustom = true
                        } else {
                            choosingCustom = false
                            changeKey(to: HindolaKey.presets[i].modifiers)
                        }
                    })) {
                    ForEach(HindolaKey.presets.indices, id: \.self) { i in
                        Text("\(HindolaKey.presets[i].name)  \(HindolaKey.presets[i].modifiers.symbols)").tag(i)
                    }
                    Text("Custom…").tag(-1)
                }
                .frame(maxWidth: 380)
                Spacer()
            }
            if choosingCustom || presetIndex == nil {
                HStack {
                    ModifierPicker(modifiers: $draft, allowShift: false)
                    Button("Use this key") {
                        choosingCustom = false
                        changeKey(to: draft)
                    }
                    .disabled(!HindolaKey.isValid(draft) || draft == settings.hindolaKey)
                    if !HindolaKey.isValid(draft) {
                        Text("Pick at least two, including ⌃ or ⌘.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Toggle("Scroll with the Hindola key too (\(settings.hindolaKey.symbols) + scroll)", isOn: Binding(
                get: { settings.scrollWithHindolaKey }, set: { store.settings.setScrollWithHindolaKey($0) }))
            Text("Every shortcut below you haven't set yourself is built on \(settings.hindolaKey.symbols): the key alone, with Shift (\(HindolaKey.shifted(settings.hindolaKey).symbols)) for moving, and \(HindolaKey.projects(settings.hindolaKey).symbols) for projects.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 4)
    }

    /// Applies the new key, registers its shortcuts at once (so a refusal by
    /// another app shows) and, if anything is shadowed, lets the user decide.
    private func changeKey(to key: Modifiers) {
        let previous = store.settings
        var next = previous
        guard key != previous.hindolaKey, next.setHindolaKey(key) else { return }
        let shadows = HindolaKey.clashes(in: next.bindings, existing: previous.bindings)
        store.settings = next
        Hotkeys.shared.install(next)
        let refused = Hotkeys.shared.failed
        review = shadows.isEmpty && refused.isEmpty ? nil : KeyReview(previous: previous, shadows: shadows, refused: refused)
    }

    private func reviewBanner(_ r: KeyReview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(store.settings.hindolaKey.words) is the Hindola key now. Some of its shortcuts meet others:", systemImage: "exclamationmark.triangle")
                .font(.callout.bold())
            ForEach(r.shadows.prefix(5), id: \.combo) { clash in
                let names = clash.actions.compactMap { Action(id: $0)?.title }.joined(separator: ", ")
                Text("\(KeyNames.name(clash.combo)) (\(names)) also \(clash.what).").font(.caption)
            }
            if r.shadows.count > 5 {
                Text("...and \(r.shadows.count - 5) more.").font(.caption)
            }
            if !r.refused.isEmpty {
                Text("Another app already holds \(r.refused.map(KeyNames.name).joined(separator: ", ")), so those do nothing.").font(.caption)
            }
            HStack {
                Button("Keep \(store.settings.hindolaKey.symbols)") { review = nil }
                Button("Go back to \(r.previous.hindolaKey.symbols)") {
                    store.settings = r.previous
                    Hotkeys.shared.install(r.previous)
                    review = nil
                }
                Text("Shortcuts you set yourself are never changed.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        .foregroundStyle(.primary)
    }
}

/// Shows an action's shortcuts; click to record a replacement, ⌫ to clear,
/// Esc to cancel.
private struct ShortcutRecorder: View {
    @Binding var combos: [KeyCombo]
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? "Type shortcut…" : (combos.isEmpty ? "None" : combos.map(KeyNames.name).joined(separator: "  ")))
                .font(.callout.monospaced())
                .frame(minWidth: 120)
        }
        .buttonStyle(.bordered)
        .tint(recording ? .accentColor : nil)
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        Hotkeys.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = KeyNames.modifiers(event.modifierFlags)
            switch event.keyCode {
            case 53: break
            case 51 where modifiers.isEmpty: combos = []
            default:
                guard !modifiers.isEmpty else { return nil }
                combos = [KeyCombo(UInt32(event.keyCode), modifiers)]
            }
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { Hotkeys.shared.install(Store.shared.settings) }
        recording = false
    }
}

private struct ProjectsTab: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("A project is a saved strip. Opening one launches its apps and lays them out in order. The first nine open with \(HindolaKey.projects(store.settings.hindolaKey).symbols)1-9; any project opens with hindola://project/Name.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List {
                ForEach($store.projects) { $project in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            if let i = store.projects.firstIndex(where: { $0.id == project.id }), i < 9 {
                                Text(KeyNames.shortcut(.openProject(i + 1), in: store.settings)).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            TextField("Name", text: $project.name).textFieldStyle(.plain).font(.headline)
                            Button("Open") { Engine.shared.open(project) }
                            Button(role: .destructive) {
                                store.projects.removeAll { $0.id == project.id }
                            } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        }
                        Text(project.slots.map { "\($0.appName) \(Int(($0.width * 100).rounded()))%" }.joined(separator: "  ·  "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onMove { store.projects.move(fromOffsets: $0, toOffset: $1) }
            }
            Text("Save a project from the menu bar: Projects › Save current strip. Drag to reorder.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct LicenseTab: View {
    var body: some View {
        Form {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.0"
            LabeledContent("Version", value: version)
            Text("Hindola is free, private, and offline. No account, no telemetry, and no licence key required.")
            HStack {
                Button("Visit hindola.app") {
                    if let url = URL(string: "https://hindola.app/") { NSWorkspace.shared.open(url) }
                }
                Button("Support") {
                    if let url = URL(string: "mailto:\(Links.supportEmail)") { NSWorkspace.shared.open(url) }
                }
            }
            Text("Made by Quiet Hinge.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

import AppKit
import HindolaCore
import HindolaEngine
import SwiftUI

/// Borderless panels: the overview, the shortcut sheet and the focus border.
final class Panels {
    static let shared = Panels()

    private var overview: KeyPanel?
    var overviewOpen: Bool { overview != nil }
    private var overviewModel: OverviewModel?
    private var sheet: KeyPanel?
    private var border: NSWindow?
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?

    // MARK: Overview

    func toggleOverview() {
        if overview != nil { closeOverview(focus: nil); return }
        closeSheet()
        let model = OverviewModel()
        overviewModel = model
        guard !model.columns.isEmpty, let screen = NSScreen.main else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        let panel = KeyPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .modalPanel
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: FlowView(model: model) { [weak self] column in
            self?.closeOverview(focus: column)
        })
        panel.setFrame(screen.frame, display: true)
        overview = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        announceOverview(model)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            guard let self, self.overview != nil else { return event }
            if event.type == .scrollWheel {
                model.scroll(event)
                return nil
            }
            let shift = event.modifierFlags.contains(.shift)
            switch event.keyCode {
            case 53: self.closeOverview(focus: nil)                                   // Esc
            case 36, 76, 49: self.closeOverview(focus: model.selected)                 // Return, Enter, Space
            case 123, 4: shift ? model.move(-1) : model.select(model.selected - 1)     // ← H
            case 124, 37: shift ? model.move(1) : model.select(model.selected + 1)     // → L
            default:
                if let n = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(n) {
                    self.closeOverview(focus: n - 1)
                }
            }
            return nil
        }
        if Store.shared.settings.windowPreviews { model.loadPreviews() }
    }

    /// Tells VoiceOver the overview opened and where focus is.
    private func announceOverview(_ model: OverviewModel) {
        let n = model.columns.count
        let text = "Overview: \(n) column\(n == 1 ? "" : "s"), column \(model.selected + 1) focused"
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func closeOverview(focus column: Int?) {
        overviewModel?.cancelPreviews()
        overviewModel = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        overview?.orderOut(nil)
        overview = nil
        if let column {
            Engine.shared.overviewFocus(column: column)
        } else {
            previousApp?.activate(options: [])
        }
    }

    // MARK: Shortcut sheet

    func toggleCheatSheet() {
        if sheet != nil { closeSheet(); return }
        guard let screen = NSScreen.main else { return }
        let size = CGSize(width: 760, height: 520)
        let panel = KeyPanel(
            contentRect: CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                                width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .modalPanel
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: CheatSheetView(settings: Store.shared.settings))
        panel.setAccessibilityLabel("Hindola shortcuts")
        panel.orderFrontRegardless()
        sheet = panel
        // Esc or a click outside dismisses it (the sheet's own shortcut toggles it through
        // the hot key). Other keys and bare modifiers leave it open.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.sheet === panel, self.sheetMonitor == nil else { return }
            self.sheetMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                if event.type == .keyDown, event.keyCode != 53 { return }
                self?.closeSheet()
            }
        }
    }

    private var sheetMonitor: Any?

    private func closeSheet() {
        if let sheetMonitor { NSEvent.removeMonitor(sheetMonitor) }
        sheetMonitor = nil
        sheet?.orderOut(nil)
        sheet = nil
    }

    // MARK: Focus border

    func updateBorder() {
        let settings = Store.shared.settings
        guard settings.focusBorder, overview == nil, let axFrame = Engine.shared.focusedFrame() else {
            border?.orderOut(nil)
            return
        }
        let frame = Coordinates.toAppKit(axFrame)
        let inset = -settings.borderWidth
        let rect = frame.insetBy(dx: inset, dy: inset)
        if border == nil {
            let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = true
            w.hasShadow = false
            w.level = .floating
            // Transient: macOS hides it during Mission Control and App Exposé.
            w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
            w.contentView = BorderView()
            border = w
        }
        (border?.contentView as? BorderView)?.lineWidth = settings.borderWidth
        border?.setFrame(rect, display: true)
        border?.orderFront(nil)
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class BorderView: NSView {
    var lineWidth: Double = 3 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2),
                                xRadius: 10 + lineWidth / 2, yRadius: 10 + lineWidth / 2)
        path.lineWidth = lineWidth
        NSColor.controlAccentColor.withAlphaComponent(0.6).setStroke()
        path.stroke()
    }
}

// MARK: Shortcut sheet

struct CheatSheetView: View {
    let settings: Preferences

    var body: some View {
        let groups = ["Focus", "Move", "Size and mode", "Hindola"]
        let bound = Action.settings.filter { !settings.combos(for: $0).isEmpty }
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Hindola shortcuts").font(.title2.bold())
                Spacer()
                Text("Hindola key \(settings.hindolaKey.symbols) (\(settings.hindolaKey.words))")
                    .font(.callout.monospaced()).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 28) {
                ForEach(groups, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group).font(.headline)
                        ForEach(Action.fixed.filter { $0.group == group }, id: \.id) { action in
                            row(action.title, settings.combos(for: action).first.map(KeyNames.name) ?? "-")
                        }
                        if group == "Focus" { row("Column 1-9", settings.combos(for: .focusColumn(1)).first.map { $0.modifiers.symbols + "1-9" } ?? "-") }
                        if group == "Hindola" {
                            row("Project 1-9", settings.combos(for: .openProject(1)).first.map { $0.modifiers.symbols + "1-9" } ?? "-")
                            row("Scroll strip", settings.scrollModifiers.symbols + " scroll")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Settings").font(.headline)
                if bound.isEmpty {
                    Text("No settings have a shortcut yet. Add some in Settings > Shortcuts.").font(.callout).foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: 2), alignment: .leading, spacing: 6) {
                        ForEach(bound, id: \.id) { action in
                            row(action.title, settings.combos(for: action).first.map(KeyNames.name) ?? "-")
                        }
                    }
                }
            }
            Text("Press Esc or click outside to close.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16).fill(.regularMaterial))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hindola shortcuts")
    }

    /// Key symbols as words, so VoiceOver doesn't have to guess.
    private func spoken(_ keys: String) -> String {
        let words: [Character: String] = ["⌃": "Control ", "⌥": "Option ", "⇧": "Shift ", "⌘": "Command "]
        return keys.map { words[$0] ?? String($0) }.joined()
    }

    private func row(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title).font(.callout)
            Spacer(minLength: 8)
            Text(keys).font(.callout.monospaced()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(spoken(keys))")
    }
}

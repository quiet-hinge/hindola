import AppKit
import Combine
import HindolaCore
import HindolaEngine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = Store.shared
    private let engine = Engine.shared
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var permissionTimer: Timer?
    /// Paused because Stage Manager came on; resumes when it goes off.
    private var pausedForStageManager = false
    private var stageManagerWasOn = false
    /// Accessibility was turned off while Hindola was running.
    private var lostAccess = false
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        // `defaults write com.avisekdas.hindola debugLog -bool true` logs every
        // engine decision to ~/Library/Logs/Hindola/swipe.log.
        engine.debug = swipeLog.verbose
        Hotkeys.shared.onAction = { [weak self] action in self?.engine.perform(action) }
        Hotkeys.shared.install(store.settings)
        ScrollTap.shared.modifiers = store.settings.scrollModifiers
        ScrollTap.shared.titleBarSwipe = store.settings.titleBarSwipe
        store.onEngineChange = { [weak self] in
            Panels.shared.updateBorder()
            StripIndicator.shared.update()
            DropMarkerPanel.shared.update(Engine.shared.dropMarker)
            ScrollTap.shared.updateBands(Engine.shared.titleBarBands())
            self?.updateIcon()
        }
        // Reduce Motion turns glides and coasting off (the engine asks the store).
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.engine.settingsChanged() }
        store.$settings.dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] settings in
                Hotkeys.shared.install(settings)
                ScrollTap.shared.modifiers = settings.scrollModifiers
                ScrollTap.shared.titleBarSwipe = settings.titleBarSwipe
                self?.engine.settingsChanged()
            }
            .store(in: &cancellables)

        Updates.shared.start()
        // Setup problems alone show in the menu instead of reopening this.
        if !Permissions.accessibility || !UserDefaults.standard.bool(forKey: "welcomed") {
            showWelcome()
        }
        Recovery.startGuard()
        startWhenTrusted()
        watchStageManager()
    }

    /// Stage Manager hides the windows Hindola lays out: pause while it's on.
    private func watchStageManager() {
        func check() {
            let on = SetupCheck.stageManagerOn
            if on, !stageManagerWasOn, !engine.paused {
                engine.setPaused(true)
                pausedForStageManager = true
            } else if !on, stageManagerWasOn, pausedForStageManager {
                if engine.paused { engine.setPaused(false) }
                pausedForStageManager = false
            }
            // Resumed by hand: Stage Manager no longer owns the pause.
            if !engine.paused { pausedForStageManager = false }
            stageManagerWasOn = on
        }
        check()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in check() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.saveSession()
        engine.releaseWindows()
    }

    /// The engine starts as soon as Accessibility is granted; no relaunch needed.
    private func startWhenTrusted() {
        if Permissions.accessibility {
            MacPlatform.shared.start(engine)
            ScrollTap.shared.start()
            watchAccess()
            return
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard Permissions.accessibility else { return }
            timer.invalidate()
            guard let self else { return }
            MacPlatform.shared.start(self.engine)
            ScrollTap.shared.start()
            self.watchAccess()
        }
    }

    /// Accessibility can be switched off while Hindola runs. Hindola then can't
    /// move anything, including windows it set aside, so say so; when access
    /// comes back, lay everything out again.
    private func watchAccess() {
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            let trusted = Permissions.accessibility
            if !trusted, !lostAccess {
                lostAccess = true
                updateIcon()
                showWelcome()
            } else if trusted, lostAccess {
                lostAccess = false
                updateIcon()
                engine.settingsChanged()
            }
        }
    }

    private func updateIcon() {
        let image = engine.paused || lostAccess
            ? NSImage(systemSymbolName: "pause.rectangle", accessibilityDescription: "Hindola paused")
            : NSImage(named: "MenuBarIcon")
        image?.isTemplate = true
        image?.size = NSSize(width: 22, height: 18)
        statusItem.button?.image = image
    }

    // MARK: URL scheme: hindola://action/focusLeft, hindola://project/Name

    func application(_ application: NSApplication, open urls: [URL]) {
        guard store.settings.allowURLControl else { return }
        for url in urls where url.scheme == "hindola" {
            let value = url.pathComponents.dropFirst().joined(separator: "/").removingPercentEncoding ?? ""
            switch url.host {
            case "action": if let action = Action(id: value) { engine.perform(action) }
            case "project": if let p = store.projects.first(where: { $0.name.caseInsensitiveCompare(value) == .orderedSame }) { engine.open(p) }
            case "settings": showSettings()
            case "quit": NSApp.terminate(nil)
            default: break
            }
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if !Permissions.accessibility {
            if lostAccess { menu.addItem(disabled("Accessibility access was turned off: windows Hindola set aside are out of sight")) }
            menu.addItem(item("Grant Accessibility access…") { Permissions.openAccessibilitySettings() })
            menu.addItem(.separator())
        }
        let refused = Hotkeys.shared.failed.count
        if refused > 0 {
            menu.addItem(item("\(refused) shortcut\(refused == 1 ? " is" : "s are") taken by another app…") { [weak self] in self?.showSettings() })
            menu.addItem(.separator())
        }
        let pause = item(engine.paused ? "Resume" : "Pause") { [weak self] in self?.engine.setPaused(!(self?.engine.paused ?? false)) }
        menu.addItem(pause)
        let undo = item("Undo last layout change", .undo) { [weak self] in self?.engine.perform(.undo) }
        // The menu enables items by their action: none greys it out.
        if !engine.canUndo || engine.paused { undo.action = nil }
        menu.addItem(undo)
        if pausedForStageManager { menu.addItem(disabled("Paused while Stage Manager is on")) }
        menu.addItem(disabled("\(engine.managedCount) windows in the strip"))
        // The menu bar doesn't take focus, so the front app is the one you're in.
        if let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
           bundleID != Bundle.main.bundleIdentifier, app.activationPolicy == .regular {
            let name = app.localizedName ?? bundleID
            let floats = store.settings.rule(for: bundleID)?.float == true
            let toggle = item("Float \(name)") { [weak self] in self?.setFloat(!floats, bundleID: bundleID, name: name) }
            toggle.state = floats ? .on : .off
            menu.addItem(toggle)
        }
        menu.addItem(.separator())
        menu.addItem(item("Overview", .overview) { [weak self] in self?.engine.perform(.overview) })
        menu.addItem(item("Shortcut sheet", .cheatSheet) { [weak self] in self?.engine.perform(.cheatSheet) })
        menu.addItem(.separator())

        let projects = NSMenu()
        for (i, project) in store.projects.enumerated() {
            projects.addItem(item(project.name, i < 9 ? .openProject(i + 1) : nil) { [weak self] in self?.engine.open(project) })
        }
        if !store.projects.isEmpty { projects.addItem(.separator()) }
        projects.addItem(item("Save current strip as a project…") { [weak self] in self?.saveProject() })
        let projectsItem = NSMenuItem(title: "Projects", action: nil, keyEquivalent: "")
        projectsItem.submenu = projects
        menu.addItem(projectsItem)

        menu.addItem(.separator())
        menu.addItem(item("Settings…") { [weak self] in self?.showSettings() })
        let problems = SetupCheck.problems().count
        menu.addItem(item(problems > 0 ? "Setup check: \(problems) thing\(problems == 1 ? "" : "s") to look at…" : "Setup check…") { [weak self] in self?.showWelcome() })
        menu.addItem(.separator())
        menu.addItem(item("About Hindola") {
            NSApp.activate(ignoringOtherApps: true)
            // The maker's studio name; the copyright line (Info.plist) carries the legal name.
            let credits = NSAttributedString(string: "Made by Quiet Hinge", attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor,
            ])
            NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        })
        menu.addItem(item("Check for Updates…") { Updates.shared.check() })
        menu.addItem(item("Send Feedback…") {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let subject = "Hindola \(version) feedback".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            if let url = URL(string: "mailto:\(Links.supportEmail)?subject=\(subject)") { NSWorkspace.shared.open(url) }
        })
        menu.addItem(.separator())
        menu.addItem(item("Quit Hindola") { NSApp.terminate(nil) })
    }

    /// Floating apps keep their own windows; the engine lets go of them or
    /// takes them back when settings change.
    private func setFloat(_ float: Bool, bundleID: String, name: String) {
        if let i = store.settings.rules.firstIndex(where: { $0.bundleID == bundleID }) {
            store.settings.rules[i].float = float
        } else if float {
            store.settings.rules.append(AppRule(bundleID: bundleID, name: name, float: true))
        }
    }

    private func item(_ title: String, _ action: Action? = nil, _ run: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, run: run)
        if let action, let combo = store.settings.combos(for: action).first {
            item.title = "\(title)    \(KeyNames.name(combo))"
        }
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func saveProject() {
        let alert = NSAlert()
        alert.messageText = "Save this strip as a project"
        alert.informativeText = "Hindola will reopen these apps and lay them out in this order when you open the project."
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Project name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let project = engine.captureCurrent(name: name) else { return }
        store.projects.removeAll { $0.name == name }
        store.projects.append(project)
    }

    // MARK: Windows

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 520),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Hindola Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView().environmentObject(store))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func showWelcome() {
        if welcomeWindow == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 520),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Welcome to Hindola"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: WelcomeView { [weak self] in
                UserDefaults.standard.set(true, forKey: "welcomed")
                self?.welcomeWindow?.close()
            })
            window.center()
            welcomeWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        welcomeWindow?.makeKeyAndOrderFront(nil)
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

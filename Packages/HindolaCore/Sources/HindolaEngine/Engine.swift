import CoreGraphics
import Foundation
import HindolaCore

/// Owns the strips, tracks windows and turns actions into window moves.
/// It talks to macOS only through `Platform`, so the same engine runs the
/// real app and the simulator. Everything runs on one thread.
public final class Engine {
    private let platform: Platform
    private let host: EngineHost
    private var observed: Set<pid_t> = []
    private var windows: [WindowID: ManagedWindow] = [:]
    private var nextID = 1
    private var displays: [Display] = []
    private var strips: [CGDirectDisplayID: Strip] = [:]
    /// Windows taken out of the strip by the user (float) or by macOS
    /// (minimised, app hidden). Still tracked so they can come back.
    private var floating: Set<WindowID> = []
    private var parked: Set<WindowID> = []
    /// Windows on another Space: out of the strip, with the place they had,
    /// so each Space keeps its own arrangement.
    private var elsewhere: [WindowID: (display: CGDirectDisplayID, index: Int, width: Double)] = [:]
    private var previousWidth: [WindowID: Double] = [:]
    /// Each window's frame before Hindola first moved it; restored on quit
    /// and pause.
    private var original: [WindowID: CGRect] = [:]
    /// Frames left over from a run that didn't quit cleanly.
    private var recovered: [OriginalFrame] = []
    private var originalsDirty = false
    /// Last frame we set, to tell our own moves from the user's.
    private var applied: [WindowID: CGRect] = [:]
    /// When each window was last asked for a different size.
    private var appliedAt: [WindowID: Double] = [:]
    private var userEditTimers: [WindowID: Cancellable] = [:]
    /// Windows last placed out of sight (tabs behind, overflow parked).
    private var parkedLast: Set<WindowID> = []
    /// Sizes an app takes instead of the one asked (Terminal rounding down):
    /// asked for `asked`, ask for `got` instead.
    private var preferred: [WindowID: (asked: CGSize, got: CGSize)] = [:]
    /// The size an app last insisted on, to stop asking after a repeat.
    private var lastRefusal: [WindowID: CGSize] = [:]
    /// Windows changed while the mouse button was down: the user's doing.
    private var userTouched: Set<WindowID> = []
    /// A window the app changed right after a click, with no button held
    /// while it changed: a zoom (double-click on the title bar, the green
    /// button, Window > Zoom). `onTitleBar`: the click was on the window's
    /// own title bar or toolbar; otherwise it came from somewhere else
    /// (the menu bar and its menus).
    private var zoomClicks: [WindowID: (onTitleBar: Bool, double: Bool, at: Double, up: Double)] = [:]
    /// The button release a zoom last answered to: one click, one toggle.
    private var zoomClickUsed = -Double.infinity
    private var activeDisplayID: CGDirectDisplayID?
    private var pendingProject: (project: Project, key: CGDirectDisplayID, until: Double)?
    /// Session to restore while apps are still opening their windows after login.
    private var pendingRestore: (session: Session, until: Double)?
    /// Windows in full screen live in their own Space; they rejoin on exit.
    private var fullScreen: Set<WindowID> = []
    /// macOS moves windows itself after a display change; don't read those
    /// moves as the user's.
    private var ignoreEditsUntil = -Double.infinity
    private var scheduledRender: Set<CGDirectDisplayID> = []
    /// Displays in zoom: the focused window fills the screen and the rest
    /// wait out of sight. Focus moves keep the zoom; anything else ends it.
    private var zoomed: Set<CGDirectDisplayID> = []
    /// Windows moved off a display that went away (undocking), with the
    /// display's UUID and their place there, so they go back when it returns.
    private var homes: [WindowID: (uuid: String, index: Int, width: Double)] = [:]
    /// Each display's strip before its last few layout changes, newest last.
    private var history: [CGDirectDisplayID: [Strip]] = [:]
    private let historyDepth = 10
    /// When each window was last focused, so an app's new windows can
    /// stack with the one you were in.
    private var focusedAt: [WindowID: Double] = [:]
    private var started = false

    // Motion: the strip glides between offsets, and windows that change
    // place glide from where they were.
    private struct OffsetTween {
        var from: Double, to: Double, start: Double, duration: Double, focusOnEnd: Bool
    }
    private struct ShiftTween {
        var from: Double, start: Double, duration: Double
    }
    private var offsetTweens: [CGDirectDisplayID: OffsetTween] = [:]
    private var shiftTweens: [WindowID: ShiftTween] = [:]
    private var ticker: Cancellable?
    /// The strip under the fingers, while a swipe is in progress.
    private var dragging: CGDirectDisplayID?
    private var dragSamples: [(time: Double, delta: Double)] = []
    private var wheelIdle: Cancellable?
    /// Smallest width each window accepts, learned when an app refuses to
    /// shrink further, so its column leaves room instead of overlapping.
    private var minimumWidth: [WindowID: Double] = [:]
    private var minimumHeight: [WindowID: Double] = [:]
    /// Apps that size in steps (Terminal rows and columns) round a request
    /// up. Asking for this much less lets the result land inside the slot.
    private var rounding: [WindowID: CGSize] = [:]
    /// Up to this much over the slot is taken for rounding first; asking for
    /// this much less shows whether it was (the window lands inside) or a
    /// minimum (it stays as big).
    private let roundingLimit = 24.0
    /// The size each visible window's place in the layout allows, before any
    /// rounding allowance: what it should end up at.
    private var slots: [WindowID: CGSize] = [:]
    /// Windows that came out bigger than their slot and are being watched,
    /// with the size seen last and when. Apps take a moment to apply a size
    /// (some report the old one for a while), so a refusal counts only when
    /// the same size is seen twice with no new request between.
    private var negotiating: [WindowID: Cancellable] = [:]
    private var lookedAt: [WindowID: (size: CGSize, time: Double)] = [:]
    private let settleTime = 0.15
    /// Counts for the simulator's reports.
    public private(set) var stats = Stats()

    public struct Stats {
        public var frameSets = 0
        public var maxFrameSetsPerRender = 0
    }

    public private(set) var paused = false { didSet { host.engineChanged() } }
    /// Verbose decision log (simulator traces).
    public var debug = false
    private func note(_ message: @autoclosure () -> String) { if debug { host.log(message()) } }

    private var settings: Preferences {
        var p = host.settings
        if host.reduceMotion {
            p.animate = false
            p.coast = 0
        }
        return p
    }
    private var options: LayoutOptions { settings.layout }

    public init(platform: Platform, host: EngineHost) {
        self.platform = platform
        self.host = host
    }

    // MARK: Lifecycle

    /// Begins managing windows. The platform reports app and display
    /// changes through the `app...`, `spaceChanged` and `screensChanged` calls.
    public func start() {
        guard !started else { return }
        started = true
        displays = platform.currentDisplays()
        recovered = host.loadOriginals()
        for app in platform.runningApps() { observe(app, adopting: true) }
        if settings.restoreSession, let session = host.loadSession() {
            pendingRestore = (session, platform.now + 90)
            restoreSession()
        }
        if let front = platform.frontmostPID { appActivated(front) }
        layoutAll(reveal: true)
        scheduleSessionSaves()
        scheduleSweeps()
    }

    private func scheduleSweeps() {
        platform.after(3) { [weak self] in
            self?.sweep()
            self?.scheduleSweeps()
        }
    }

    /// A safety net for what notifications miss: apps that were slow to
    /// accept an observer, windows that became tileable late (Electron sets
    /// the subrole after a moment), and tracked windows left out of every
    /// strip. Moves nothing unless something was found.
    public func sweep() {
        // Not while the user is dragging a window or the strip.
        guard started, !paused, !platform.mouseDown, dragging == nil else { return }
        for app in platform.runningApps() where app.regular && !observed.contains(app.pid) && !isOwn(pid: app.pid, bundleID: app.bundleID) {
            observe(app)
        }
        var found = applyTitleRules()
        for pid in observed where platform.isResponsive(pid) {
            for window in platform.windows(of: pid) where adopt(window, initial: false) != nil { found = true }
        }
        let placed = Set(strips.values.flatMap(\.windowIDs))
        for (id, w) in windows where !placed.contains(id) && !floating.contains(id) && !parked.contains(id)
            && !fullScreen.contains(id) && elsewhere[id] == nil {
            guard let frame = w.frame, let display = display(containing: frame) ?? activeDisplay,
                  !settings.disabledDisplays.contains(display.name) else { continue }
            note("sweep: \(w.title) was in no strip")
            let width = settings.rule(for: w.bundleID)?.width ?? settings.profile(for: display.displayClass).initial
            strips[display.id, default: Strip()].insert(id, width: width, focus: false)
            found = true
        }
        if found { layoutAll(reveal: true) }
    }

    private func scheduleSessionSaves() {
        platform.after(60) { [weak self] in
            self?.saveSession()
            self?.scheduleSessionSaves()
        }
    }

    public func appLaunched(_ app: AppRef) { if started { observe(app) } }
    public func appTerminated(_ pid: pid_t) { if started { forget(pid: pid) } }
    /// macOS announces a Space switch before its window lists have caught
    /// up, so look again shortly after.
    public func spaceChanged() {
        note("space changed")
        guard started else { return }
        rescan()
        for delay in [0.4, 1.2] { platform.after(delay) { [weak self] in self?.rescan() } }
    }

    private func restoreSession() {
        guard let pending = pendingRestore else { return }
        if platform.now > pending.until { pendingRestore = nil; return }
        for display in displays {
            if let project = pending.session.strips[display.uuid] { arrange(project, on: display.id, replacing: true, quietly: true) }
        }
    }

    public func saveSession() {
        // Until the restore window closes, the old session is still the truth.
        guard started, pendingRestore == nil || platform.now > pendingRestore!.until else { return }
        pendingRestore = nil
        var session = Session(strips: [:])
        for display in displays {
            guard let strip = strips[display.id], !strip.isEmpty else { continue }
            session.strips[display.uuid] = capture(name: display.name, strip: strip)
        }
        host.saveSession(session)
    }

    public func setPaused(_ value: Bool) {
        if value { releaseWindows() }
        zoomed.removeAll()
        paused = value
        if !paused {
            // Whatever the user arranged while paused is the new "before".
            for (id, w) in windows where !fullScreen.contains(id) { if let frame = w.frame { original[id] = frame } }
            originalsChanged()
            applied.removeAll()
            // Titles may have changed while paused.
            _ = applyTitleRules()
            layoutAll(reveal: true)
            // Windows were just put back and are being moved again; some apps
            // settle a moment later. Look once more when they have.
            platform.after(0.8) { [weak self] in
                guard let self, !self.paused else { return }
                self.applied.removeAll()
                self.layoutAll(reveal: false)
            }
        }
    }

    /// Puts every window back the way it was before Hindola moved it (size
    /// and position), so quitting or pausing leaves the desktop as it was.
    /// Windows whose old spot is no longer on any display come back onto
    /// their current one.
    public func releaseWindows() {
        guard started, platform.trusted else { return }
        stopMotion()
        // Every app gets its chance to answer, even one that was slow a moment ago.
        platform.willRelease()
        var targets: [(window: ManagedWindow, frame: CGRect)] = []
        for (id, w) in windows where !floating.contains(id) && !fullScreen.contains(id) {
            guard let current = applied[id] ?? w.frame else { continue }
            var target = original[id] ?? current
            let home = display(containing: target) ?? display(containing: current) ?? displays.first
            if let v = home?.visible, !displays.contains(where: { $0.visible.intersection(target).width > 100 }) {
                let width = min(target.width, v.width), height = min(target.height, v.height)
                target = CGRect(x: min(max(target.minX, v.minX), v.maxX - width),
                                y: min(max(target.minY, v.minY), v.maxY - height), width: width, height: height)
            }
            targets.append((w, target))
        }
        // Apps that animate their own moves (Chromium, Electron) can land
        // short with Enhanced User Interface on.
        var enhanced: [pid_t] = []
        for pid in Set(targets.map(\.window.pid)) where platform.enhancedUI(pid) {
            platform.setEnhancedUI(pid, false)
            enhanced.append(pid)
        }
        func back(_ t: (window: ManagedWindow, frame: CGRect)) -> Bool {
            guard let f = t.window.frame else { return !t.window.exists }
            // Apps that size in whole rows and columns land a little off the size.
            return abs(f.minX - t.frame.minX) < 3 && abs(f.minY - t.frame.minY) < 3
                && abs(f.width - t.frame.width) < 24 && abs(f.height - t.frame.height) < 24
        }
        for t in targets { t.window.setFrame(t.frame, known: nil) }
        // Check every window landed, and ask once more for any that didn't.
        var missed = targets.filter { !back($0) }
        for t in missed { t.window.setFrame(t.frame, known: nil) }
        missed = missed.filter { !back($0) }
        for pid in enhanced { platform.setEnhancedUI(pid, true) }
        if !missed.isEmpty { note("release: \(missed.count) windows not back yet (an app still applying a size)") }
        applied.removeAll()
        host.clearOriginals()
    }

    private func originalsChanged() {
        guard !originalsDirty else { return }
        originalsDirty = true
        platform.after(1) { [weak self] in
            guard let self else { return }
            self.originalsDirty = false
            guard !self.paused else { return }
            self.host.saveOriginals(self.original.compactMap { id, frame in
                self.windows[id].map { OriginalFrame(pid: $0.pid, title: self.host.titleKey($0.title), frame: frame, placed: self.applied[id]) }
            })
        }
    }

    /// Settings changed: re-read and lay everything out again.
    public func settingsChanged() {
        applyFloatRules()
        applied.removeAll()
        layoutAll(reveal: true)
    }

    /// Windows of an app newly set to float go back to where they were and
    /// are let go; windows of an app no longer floating join the strip.
    private func applyFloatRules() {
        guard started else { return }
        for (id, w) in windows where settings.floats(bundleID: w.bundleID, title: w.title) { letGo(id) }
        for pid in observed {
            for window in platform.windows(of: pid) { adopt(window, initial: true) }
        }
        // Columns came and went: the window you're in keeps focus.
        if let front = platform.frontmostPID { appActivated(front) }
    }

    /// A window a rule now floats goes back to where it was and stops being tracked.
    private func letGo(_ id: WindowID) {
        guard let w = windows[id] else { return }
        if canMove, !floating.contains(id), !parked.contains(id), !fullScreen.contains(id), elsewhere[id] == nil,
           let before = original[id], displays.contains(where: { $0.visible.intersection(before).width > before.width * 0.8 }) {
            w.setFrame(before, known: nil)
        }
        drop(id)
    }

    /// Titles change after a window opens (a call becomes a meeting): a
    /// tiled window whose title now matches a float title is let go.
    /// Windows the user floated stay as they are.
    private func applyTitleRules() -> Bool {
        var found = false
        for (id, w) in windows where !floating.contains(id) && settings.floats(bundleID: w.bundleID, title: w.title) {
            note("\(w.title) now floats by its title")
            letGo(id)
            found = true
        }
        return found
    }

    /// Hindola's own windows (Settings, Welcome, overview, About, updater
    /// dialogs) must never join a strip, however they are found.
    private func isOwn(pid: pid_t, bundleID: String?) -> Bool {
        if pid == platform.ownPID { return true }
        guard let bundleID else { return false }
        return platform.ownBundlePrefixes.contains { bundleID.hasPrefix($0) }
    }

    private var canMove: Bool { started && !paused && host.mayRun && platform.trusted }

    // MARK: Apps and windows

    private func observe(_ app: AppRef, adopting: Bool = false, attempt: Int = 0) {
        let pid = app.pid
        guard app.regular, !isOwn(pid: pid, bundleID: app.bundleID), !observed.contains(pid) else { return }
        guard platform.observe(pid, { [weak self] event in self?.handle(pid, event) }) else {
            // Apps that are still launching refuse observers for a moment.
            if attempt < 8 {
                platform.after(0.4) { [weak self] in self?.observe(app, adopting: adopting, attempt: attempt + 1) }
            }
            return
        }
        observed.insert(pid)
        for window in platform.windows(of: pid) { adopt(window, initial: adopting) }
        // An app that was slow to answer may already be the one in front.
        if attempt > 0, platform.frontmostPID == pid { appActivated(pid) }
        if !adopting || attempt > 0 { layoutAll(reveal: true) }
    }

    private func forget(pid: pid_t) {
        guard observed.remove(pid) != nil else { return }
        platform.stopObserving(pid)
        let gone = windows.filter { $0.value.pid == pid }.map(\.key)
        for id in gone { drop(id) }
        layoutAll(reveal: true)
    }

    private func id(of window: ManagedWindow) -> WindowID? {
        windows.first { $0.value.isSame(window) }?.key
    }

    @discardableResult
    private func adopt(_ window: ManagedWindow, initial: Bool) -> WindowID? {
        guard id(of: window) == nil, !isOwn(pid: window.pid, bundleID: window.bundleID) else { return nil }
        // A full-screen or minimised window we meet (Hindola started after it,
        // or its app stopped floating) is watched so that coming back brings it in.
        if window.isFullScreen || window.isMinimized { platform.watch(window) }
        guard window.isTileable, window.isResizable, !settings.floats(bundleID: window.bundleID, title: window.title),
              let frame = window.frame else { return nil }
        let display = display(containing: frame) ?? activeDisplay
        guard let display, !settings.disabledDisplays.contains(display.name) else { return nil }

        let id = nextID
        nextID += 1
        windows[id] = window
        platform.watch(window)
        // Remember where it was before Hindola touches it. After a crash, the
        // last run's record is the true original.
        if let i = OriginalFrame.match(recovered, pid: window.pid, title: host.titleKey(window.title), frame: frame) {
            original[id] = recovered.remove(at: i).frame
        } else {
            original[id] = frame
        }
        originalsChanged()
        // Windows of a hidden app (Hindola started after Cmd-H) wait to be shown.
        if window.isHidden { parked.insert(id); return id }

        let profile = settings.profile(for: display.displayClass)
        var strip = strips[display.id] ?? Strip()
        let width = settings.rule(for: window.bundleID)?.width ?? profile.initial
        if initial {
            // Keep the order windows already have on screen, but not their
            // sizes: every column starts at the display's default width.
            let index = strip.columns.firstIndex { col in
                (windows[col.activeWindow]?.frame?.minX ?? 0) > frame.minX
            } ?? strip.columns.count
            strip.insert(id, width: width, at: index, focus: false)
            note("adopt \(window.title) as \(id) at column \(index); focus now \(strip.focus)")
        } else if !stackWithApp(id, window) {
            // A new window takes focus only if it's the window you're in
            // (an app that was slow to start, or a window found late by the
            // sweep, mustn't pull focus away). If macOS hasn't focused it
            // yet, its focus event moves focus to it when it does.
            let front = platform.frontmostPID == window.pid && platform.focusedWindow(of: window.pid)?.isSame(window) == true
            strip.insert(id, width: width, focus: front)
            note("adopt \(window.title) as \(id), takes focus \(front)")
            if front { activeDisplayID = display.id }
        }
        if strip.contains(id) { strips[display.id] = strip }
        if !initial {
            if pendingRestore != nil { restoreSession() }
            if let bundleID = window.bundleID { continuePendingProject(newWindowOf: bundleID) }
        }
        return id
    }

    /// A new window of an app set to stack joins the column of the app's
    /// last focused window. False if the app has none in a strip.
    private func stackWithApp(_ id: WindowID, _ window: ManagedWindow) -> Bool {
        guard settings.rule(for: window.bundleID)?.stack == true else { return false }
        let mates = windows.keys.filter { $0 != id && windows[$0]?.pid == window.pid && stripKey(of: $0) != nil }
        guard let anchor = mates.max(by: { (focusedAt[$0] ?? -1, $0) < (focusedAt[$1] ?? -1, $1) }),
              let key = stripKey(of: anchor), var strip = strips[key], let (c, _) = strip.locate(anchor) else { return false }
        let front = platform.frontmostPID == window.pid
        let keep = strip.focusedWindow
        strip.insert(id, width: strip.columns[c].width, at: c + 1, focus: false)
        strip.stack(id, onto: c)
        if !front, let keep { strip.focus(window: keep) }
        strips[key] = strip
        if front { activeDisplayID = key }
        note("adopt \(window.title) as \(id), stacked with \(windows[anchor]?.title ?? "?")")
        return true
    }

    /// When a tracked window last went away (closed or its app quit).
    private var lastWindowGone = -10.0
    /// When Hindola last asked each app to focus one of its windows: the
    /// activation that follows is ours, not the user switching apps.
    private var selfFocusAt: [pid_t: Double] = [:]

    private func focusWindow(_ id: WindowID) {
        guard let w = windows[id] else { return }
        selfFocusAt[w.pid] = platform.now
        w.focus()
    }

    /// Removes a window from every strip and stops tracking it.
    private func drop(_ id: WindowID) {
        lastWindowGone = platform.now
        note("drop \(windows[id]?.title ?? "?")")
        for key in strips.keys { strips[key]?.remove(id) }
        if let w = windows[id] { platform.unwatch(w) }
        windows[id] = nil
        floating.remove(id)
        parked.remove(id)
        fullScreen.remove(id)
        elsewhere[id] = nil
        homes[id] = nil
        applied[id] = nil
        appliedAt[id] = nil
        previousWidth[id] = nil
        if original.removeValue(forKey: id) != nil { originalsChanged() }
        shiftTweens[id] = nil
        minimumWidth[id] = nil
        minimumHeight[id] = nil
        rounding[id] = nil
        slots[id] = nil
        lookedAt[id] = nil
        negotiating.removeValue(forKey: id)?.cancel()
        userTouched.remove(id)
        zoomClicks[id] = nil
        lastRefusal[id] = nil
        preferred[id] = nil
        parkedLast.remove(id)
        userEditTimers.removeValue(forKey: id)?.cancel()
        focusedAt[id] = nil
    }

    private func handle(_ pid: pid_t, _ event: AppEvent) {
        switch event {
        case .created(let window):
            // Let the app finish setting up the window before judging it.
            // Some apps set the window's subrole a little later: try twice.
            for delay in [0.08, 0.5] {
                platform.after(delay) { [weak self] in
                    guard let self, self.adopt(window, initial: false) != nil else { return }
                    self.layoutAll(reveal: true)
                }
            }
        case .destroyed(let window):
            if let id = id(of: window) {
                drop(id)
                layoutAll(reveal: true)
                focusActiveWindowIfFrontAppLostIt(pid: pid)
            }
        case .focused(let window):
            if platform.frontmostPID == pid { focused(window) }
        case .moved(let window):
            if let id = id(of: window) { userMayHaveEdited(id) }
        case .resized(let window):
            note("resized \(window.title), full screen \(window.isFullScreen)")
            guard let id = id(of: window), let w = windows[id] else {
                if adopt(window, initial: false) != nil { layoutAll(reveal: true) }
                break
            }
            if w.isFullScreen {
                if fullScreen.insert(id).inserted { park(id) }
            } else if fullScreen.remove(id) != nil {
                unpark(id)
            } else {
                userMayHaveEdited(id)
            }
        case .minimized(let window):
            if let id = id(of: window) { park(id) }
        case .restored(let window):
            if let id = id(of: window) {
                unpark(id)
            } else if adopt(window, initial: false) != nil {
                layoutAll(reveal: true)
            }
        case .hidden:
            for (id, w) in windows where w.pid == pid { park(id) }
        case .shown:
            for (id, w) in windows where w.pid == pid { unpark(id) }
            for window in platform.windows(of: pid) { adopt(window, initial: false) }
            layoutAll(reveal: true)
        }
    }

    private func park(_ id: WindowID) {
        guard !floating.contains(id), parked.insert(id).inserted else { return }
        note("park \(windows[id]?.title ?? "?")")
        applied[id] = nil
        shiftTweens[id] = nil
        elsewhere[id] = nil  // else a Space switch would put the hidden window back in a strip
        for key in strips.keys { strips[key]?.remove(id) }
        // macOS may have announced the next window's focus before this one
        // left: removing the column mustn't move focus away from it.
        if let front = frontWindowID(), front != id, let key = stripKey(of: front) {
            strips[key]?.focus(window: front)
        }
        layoutAll(reveal: true)
    }

    private func unpark(_ id: WindowID) {
        note("unpark \(windows[id]?.title ?? "?"): parked \(parked.contains(id)), minimized \(windows[id]?.isMinimized ?? false), full screen \(windows[id]?.isFullScreen ?? false)")
        guard parked.contains(id), let w = windows[id], !w.isMinimized, !w.isFullScreen,
              parked.remove(id) != nil, let frame = w.frame,
              let display = display(containing: frame) ?? activeDisplay else { return }
        let width = settings.rule(for: w.bundleID)?.width ?? settings.profile(for: display.displayClass).initial
        // It takes focus only if it's the window you're in (a Space or app may have focus elsewhere).
        strips[display.id, default: Strip()].insert(id, width: width, focus: frontWindowID() == id)
        layoutAll(reveal: true)
    }

    /// An app came to the front (click, Cmd-Tab, Dock).
    public func appActivated(_ pid: pid_t) {
        note("app \(pid) activated, observed \(observed.contains(pid)), focused window \(platform.focusedWindow(of: pid)?.title ?? "none")")
        guard started, observed.contains(pid), let window = platform.focusedWindow(of: pid) else { return }
        focused(window, appSwitch: true)
    }

    /// The user focused a window by clicking, Cmd-Tab or the Dock: scroll it into view.
    private func focused(_ window: ManagedWindow, appSwitch: Bool = false) {
        guard let id = id(of: window) else { note("focused \(window.title): untracked"); return }
        note("focused \(window.title)")
        // A window set aside (hidden app, minimised) is back if it's focused.
        if parked.contains(id), !window.isMinimized, !window.isFullScreen { unpark(id) }
        focusedAt[id] = platform.now
        guard let key = stripKey(of: id) else { return }
        if appSwitch, settings.appSwitch == .bringNext, bringNextToCurrent(id, on: key) { return }
        strips[key]?.focus(window: id)
        activeDisplayID = key
        layout(key, reveal: true)
    }

    /// Switching to another app (Dock, Cmd-Tab): its window takes the place
    /// directly right of the window you were in, or left of it where that
    /// shows both. Not for windows Hindola focused itself (the strip's focus
    /// is already there), a window you're already in, one that is fully in
    /// view, zoom, or another display. False when it did nothing.
    private func bringNextToCurrent(_ id: WindowID, on key: CGDirectDisplayID) -> Bool {
        // Right after a window closed, macOS picks the next app itself.
        guard canMove, activeDisplayID == key, !zoomed.contains(key), !platform.mouseDown, dragging == nil,
              platform.now - lastWindowGone > 1,
              platform.now - (selfFocusAt[windows[id]?.pid ?? 0] ?? -10) > 1.5,
              let display = displays.first(where: { $0.id == key }),
              var strip = strips[key], let previous = strip.focusedWindow, previous != id,
              windows[previous]?.pid != windows[id]?.pid,
              let (from, _) = strip.locate(id) else { return false }
        let vw = Double(display.visible.width), gap = options.gap
        func inView(_ s: Strip, _ column: Int) -> Bool {
            let all = Layout.onScreen(s, viewportWidth: vw, options: options)
            guard all.indices.contains(column) else { return false }
            return all[column].x - gap >= -0.5 && all[column].x + all[column].width + gap <= vw + 0.5
        }
        if inView(strip, from) { return false }
        let before = strip
        var tried: [(strip: Strip, left: Int)] = []
        for side in [1, 0] {
            var s = strip
            // `place` takes the window out first, which can shift the previous column.
            let (pc, _) = s.locate(previous)!
            let removesColumn = s.columns[from].windows.count == 1
            let prevAfter = pc - (removesColumn && from < pc ? 1 : 0)
            s.place(id, asColumnAt: prevAfter + (side == 1 ? 1 : 0))
            s.focus(window: id)
            tried.append((s, min(s.locate(id)!.column, s.locate(previous)!.column)))
        }
        // Right of the previous window unless left shows both and right doesn't.
        var chosen = tried[0]
        func bothInView(_ t: (strip: Strip, left: Int)) -> Bool {
            var s = t.strip
            Layout.reveal(&s, viewportWidth: vw, options: options)
            return inView(s, s.locate(id)!.column) && inView(s, s.locate(previous)!.column)
        }
        if !bothInView(tried[0]), bothInView(tried[1]) { chosen = tried[1] }
        strip = chosen.strip
        // If they fit together but plain scrolling would cut one, put the pair at the left edge.
        let spans = Layout.spans(strip, viewportWidth: vw, gap: gap)
        let pair = [strip.locate(id)!.column, strip.locate(previous)!.column]
        let pairWidth = pair.map { spans[$0].width }.reduce(0, +) + 3 * gap
        let align = !bothInView(chosen) && pairWidth <= vw + 0.5
        strips[key] = strip
        activeDisplayID = key
        remember(before, on: key)
        layout(key, reveal: true, alignLeft: align ? chosen.left : nil)
        return true
    }

    private func focusActiveWindowIfFrontAppLostIt(pid: pid_t) {
        guard platform.frontmostPID == pid,
              let key = activeDisplayID, let id = strips[key]?.focusedWindow else { return }
        focusWindow(id)
    }

    /// A move or resize we didn't make: the user dragged the window.
    private func userMayHaveEdited(_ id: WindowID) {
        if platform.now < ignoreEditsUntil { return }
        // Our own move reports the frame we set: nothing to do. Anything
        // else is the user (or the app) changing it, even mid-glide.
        guard let actual = windows[id]?.frame, let ours = applied[id] else { return }
        if abs(actual.minX - ours.minX) < 2, abs(actual.minY - ours.minY) < 2,
           abs(actual.width - ours.width) < 2, abs(actual.height - ours.height) < 2 { return }
        // A click on the window's title bar, or outside it (a menu), just
        // before the change: macOS may be zooming it, even to a size that
        // looks like a terminal's rounding.
        let click = recentClick(for: id, ours: ours)
        if click == nil, roundedInSlot(actual, id) { return }
        // Parked out of sight: nobody is dragging it, whatever size it lands at.
        if ours.minY >= platform.parkY - 1, actual.minY >= platform.parkY - 1 { return }
        if cancelledDrags.contains(id) {
            if platform.mouseDown { return }
            cancelledDrags.remove(id)
        }
        if platform.mouseDown {
            userTouched.insert(id); updateDropMarker(id)
        } else if let click, zoomClicks[id].map({ platform.now - $0.at > 3 }) ?? true {
            zoomClicks[id] = (click.onTitleBar, click.double, platform.now, click.up)
        }
        userEditTimers[id]?.cancel()
        userEditTimers[id] = platform.after(0.35) { [weak self] in
            self?.userEditTimers[id] = nil
            self?.settleUserEdit(id)
        }
    }

    /// The button release a window change right now may answer to: recent,
    /// not yet used; whether it was on the window's title bar or elsewhere (menus).
    private func recentClick(for id: WindowID, ours f: CGRect) -> (onTitleBar: Bool, double: Bool, up: Double)? {
        guard !platform.mouseDown, let up = platform.lastMouseUp, platform.now - up.time < 1.5, up.time > zoomClickUsed else { return nil }
        let inX = up.location.x >= f.minX - 2 && up.location.x <= f.maxX + 2
        let onTitleBar = inX && up.location.y >= f.minY - 4 && up.location.y <= f.minY + 60
        return (onTitleBar, up.clickCount >= 2, up.time)
    }

    private func settleUserEdit(_ id: WindowID) {
        // Still dragging or resizing: wait for the mouse to let go.
        if platform.mouseDown {
            userEditTimers[id] = platform.after(0.15) { [weak self] in
                self?.userEditTimers[id] = nil
                self?.settleUserEdit(id)
            }
            return
        }
        clearDropMarker()
        if cancelledDrags.remove(id) != nil, let key = stripKey(of: id) {
            // Called off with Escape: back in place.
            userTouched.remove(id)
            applied[id] = nil
            layout(key, reveal: false)
            return
        }
        guard canMove, let w = windows[id], let frame = w.frame, let key = stripKey(of: id),
              let target = applied[id], !floating.contains(id) else { return }
        let byUser = userTouched.remove(id) != nil
        // A zoom changes the window by more than an app's rounding does, or
        // moves its corner (rounding never does; Safari's zoom can differ from
        // Hindola's frame by 10 pt each way and nothing else); a double-click
        // on the title bar counts for less, as nothing else double-clicks a
        // title bar and changes the window.
        let click = zoomClicks.removeValue(forKey: id).flatMap { platform.now - $0.at <= 3 ? $0 : nil }
        let resized = max(abs(frame.width - target.width), abs(frame.height - target.height))
        let moved = hypot(frame.minX - target.minX, frame.minY - target.minY)
        let zoom = !byUser && click != nil &&
            (resized > roundingLimit || moved >= 6 || (click?.onTitleBar == true && click?.double == true && max(resized, moved) > 4))
        if abs(frame.minX - target.minX) < 2, abs(frame.minY - target.minY) < 2,
           abs(frame.width - target.width) < 2, abs(frame.height - target.height) < 2 {
            // Nothing changed (the app clamped a resize), but renders held
            // this window back while the mouse was down: catch it up.
            note("settle \(w.title): no net change")
            layout(key, reveal: false)
            return
        }
        // Zoom is not tiling, even where an app's zoom is the whole screen or
        // a half: from the window's own title bar or green button it never
        // is; from a menu a window that fills the screen is a zoom (or Fill,
        // the same for Hindola), and any other shape there is a tile.
        let isTile = tiledByMacOS(frame, asked: target, byUser: byUser)
        if zoom, click?.onTitleBar == true || !isTile || display(containing: frame).map({ fillsScreen(frame, $0.visible) }) == true {
            note("settle \(w.title): macOS zoomed it to \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)), asked \(Int(target.width))x\(Int(target.height)); Hindola zoom toggles")
            zoomClickUsed = click?.up ?? zoomClickUsed
            toggleZoomByMacOS(id, on: key)
            return
        }
        if isTile {
            note("settle \(w.title): macOS tiled it to \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)); it floats")
            floatWhereItIs(id, from: key)
            return
        }
        guard byUser else {
            note("settle \(w.title): app changed it to \(Int(frame.width))x\(Int(frame.height)), asked \(Int(target.width))x\(Int(target.height))")
            // Bigger than its slot: a minimum, rounding or just slow.
            if let slot = slots[id], frame.width > slot.width + 1 || frame.height > slot.height + 1 {
                startNegotiation(id)
                return
            }
            // A little smaller than asked (rounding down to whole rows and
            // columns), or the same change twice: the app prefers its size.
            // Remember it and ask for that from now on.
            let smallerWithinSlot = frame.width <= target.width + 1 && frame.height <= target.height + 1 &&
                Double(target.width - frame.width) <= roundingLimit && Double(target.height - frame.height) <= roundingLimit
            if smallerWithinSlot || lastRefusal[id] == frame.size {
                preferred[id] = (asked: target.size, got: frame.size)
                applied[id] = frame
                return
            }
            lastRefusal[id] = frame.size
            applied[id] = nil
            layout(key, reveal: true)
            return
        }

        // Dragged onto another display: it joins that display's strip.
        if let other = display(containing: frame), other.id != key {
            note("settle \(w.title): dragged onto \(other.name) at \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)); asked \(Int(target.minX)),\(Int(target.minY)) \(Int(target.width))x\(Int(target.height))")
            let width = strips[key].flatMap { s in s.locate(id).map { s.columns[$0.column].width } }
                ?? settings.profile(for: other.displayClass).initial
            strips[key]?.remove(id)
            var strip = strips[other.id] ?? Strip()
            let index = strip.columns.firstIndex { col in (applied[col.activeWindow]?.minX ?? 0) > frame.midX } ?? strip.columns.count
            strip.insert(id, width: width, at: index)
            strips[other.id] = strip
            activeDisplayID = other.id
            layoutAll(reveal: true)
            return
        }
        let before = strips[key]
        if abs(frame.width - target.width) >= 2, let display = displays.first(where: { $0.id == key }) {
            // Resized by hand: the column keeps the new width.
            let fraction = (Double(frame.width) + options.gap) / (Double(display.visible.width) - options.gap)
            if let (c, _) = strips[key]?.locate(id) {
                strips[key]?.columns[c].width = min(max(fraction, 0.1), 1.0)
            }
        } else if hypot(frame.minX - target.minX, frame.minY - target.minY) >= 12 {
            dropped(id, at: frame, in: key)
        }
        if let before { remember(before, on: key) }
        applied[id] = nil
        layout(key, reveal: true)
    }

    /// macOS's own tiling (a drag to a screen edge, Window > Move & Resize)
    /// put the window in a half, a quarter or the whole screen. Hindola's
    /// columns can have that shape too, so it counts only if Hindola had
    /// placed it otherwise and the user moved it: with the mouse, or by
    /// the keyboard or menu (it left the place Hindola gave it; apps don't
    /// move their own windows). Without the mouse, a window bigger than
    /// the tile (its app's minimum) counts when it jumped to the tile's
    /// corner; a mouse drag can end anywhere, so it must match the tile.
    private func tiledByMacOS(_ frame: CGRect, asked: CGRect, byUser: Bool) -> Bool {
        guard let v = display(containing: frame)?.visible else { return false }
        let moved = hypot(frame.minX - asked.minX, frame.minY - asked.minY) >= 6
        let larger = !byUser && moved ? Layout.tileShape(of: frame, in: v, orLarger: true) : nil
        guard let shape = Layout.tileShape(of: frame, in: v) ?? larger,
              Layout.tileShape(of: asked, in: v) != shape else { return false }
        return byUser || moved
    }

    /// macOS zoomed a tiled window: Hindola's own zoom takes over, whatever
    /// macOS did to the frame. A zoom while zoomed is the way out. The strip
    /// is left exactly as it was, so leaving puts every window back.
    private func toggleZoomByMacOS(_ id: WindowID, on key: CGDirectDisplayID) {
        guard var strip = strips[key] else { return }
        applied[id] = nil
        if zoomed.contains(key) {
            // Only the zoomed window can be zoomed again; others are parked.
            if strip.focusedWindow == id { zoomed.remove(key) }
        } else {
            strip.focus(window: id)
            strips[key] = strip
            activeDisplayID = key
            zoomed.insert(key)
        }
        layout(key, reveal: false)
    }

    /// The whole usable area, as far as the app allows: a terminal's zoom
    /// stops a few rows short of the bottom.
    private func fillsScreen(_ frame: CGRect, _ v: CGRect) -> Bool {
        abs(frame.minX - v.minX) <= 6 && abs(frame.minY - v.minY) <= 6
            && frame.width >= v.width - 6 && frame.height >= v.height - roundingLimit
    }

    /// Floats a window, leaving it where it is (macOS tiled it there).
    private func floatWhereItIs(_ id: WindowID, from key: CGDirectDisplayID) {
        strips[key]?.remove(id)
        floating.insert(id)
        applied[id] = nil
        shiftTweens[id] = nil
        layout(key, reveal: true)
    }

    // MARK: Undo

    /// Notes the strip as it was before a layout change the user made, if
    /// the change did anything.
    private func remember(_ before: Strip, on key: CGDirectDisplayID) {
        guard let now = strips[key], now.columns != before.columns || now.focus != before.focus else { return }
        var list = history[key] ?? []
        list.append(before)
        if list.count > historyDepth { list.removeFirst(list.count - historyDepth) }
        history[key] = list
    }

    /// The strip as it was before the last change, with windows that have
    /// gone skipped and new ones kept; nil if there is nothing to undo.
    private func undone(on key: CGDirectDisplayID, current: Strip) -> Strip? {
        guard let before = history[key]?.popLast() else { return nil }
        return Strip.restoring(before, over: current)
    }

    /// Something to undo on the active display.
    public var canUndo: Bool {
        guard let key = activeDisplay?.id else { return false }
        return history[key]?.isEmpty == false
    }

    /// Where a window dragged by its title bar would land if let go at `frame`:
    /// on the middle of another column it stacks there; anywhere else it takes
    /// that place in the strip. `marker` is what the app draws while dragging:
    /// a thin vertical line between columns (Accessibility coordinates), or
    /// the column's outline for a stack.
    private func dropPlan(_ id: WindowID, at frame: CGRect, in key: CGDirectDisplayID)
        -> (stack: Int?, index: Int, marker: CGRect)? {
        guard let strip = strips[key], let display = displays.first(where: { $0.id == key }) else { return nil }
        let point = CGPoint(x: frame.midX, y: frame.minY + min(frame.height / 2, 200))
        let shown: [(index: Int, rect: CGRect)] = strip.columns.indices.compactMap { c in
            let rects = strip.columns[c].windows.filter { $0 != id }.compactMap { applied[$0] }
            guard let first = rects.first else { return nil }
            let rect = rects.dropFirst().reduce(first) { $0.union($1) }
            return rect.intersects(display.visible) ? (c, rect) : nil
        }
        if let hit = shown.first(where: { $0.rect.insetBy(dx: $0.rect.width * 0.25, dy: 0).contains(point) }) {
            return (hit.index, hit.index, hit.rect.insetBy(dx: -3, dy: -3))
        }
        let ordered = shown.sorted { $0.rect.minX < $1.rect.minX }
        let before = ordered.first { $0.rect.midX > point.x }
        let index = before?.index ?? ordered.last.map { $0.index + 1 } ?? strip.columns.count
        let gap = options.gap
        let v = display.visible
        var x: CGFloat = v.midX
        if let before { x = before.rect.minX - CGFloat(gap) / 2 } else if let last = ordered.last { x = last.rect.maxX + CGFloat(gap) / 2 }
        x = min(max(x, v.minX + 2), v.maxX - 2)
        let line = CGRect(x: x - 2, y: v.minY + CGFloat(gap), width: 4, height: v.height - CGFloat(2 * gap))
        return (nil, index, line)
    }

    private func dropped(_ id: WindowID, at frame: CGRect, in key: CGDirectDisplayID) {
        guard var strip = strips[key], let plan = dropPlan(id, at: frame, in: key) else { return }
        if let target = plan.stack { strip.stack(id, onto: target) } else { strip.place(id, asColumnAt: plan.index) }
        strips[key] = strip
        activeDisplayID = key
    }

    // MARK: Drag to reorder

    /// While a window is dragged by its title bar: where it would land.
    public private(set) var dropMarker: CGRect?
    private var markerWindow: WindowID?
    private var cancelledDrags: Set<WindowID> = []

    /// The user is dragging a tiled window: show where it would land.
    private func updateDropMarker(_ id: WindowID) {
        guard platform.mouseDown, !cancelledDrags.contains(id), let key = stripKey(of: id),
              let frame = windows[id]?.frame, let target = applied[id],
              abs(frame.width - target.width) < 2, hypot(frame.minX - target.minX, frame.minY - target.minY) >= 12,
              display(containing: frame)?.id == key, let plan = dropPlan(id, at: frame, in: key) else {
            clearDropMarker()
            return
        }
        markerWindow = id
        if dropMarker != plan.marker {
            dropMarker = plan.marker
            host.engineChanged()
        }
    }

    private func clearDropMarker() {
        markerWindow = nil
        guard dropMarker != nil else { return }
        dropMarker = nil
        host.engineChanged()
    }

    /// Escape during a drag: the window goes back where it was and the drop
    /// is called off, even if the mouse is still down.
    @discardableResult
    public func cancelWindowDrag() -> Bool {
        guard let id = markerWindow, let key = stripKey(of: id) else { return false }
        cancelledDrags.insert(id)
        clearDropMarker()
        applied[id] = nil
        layout(key, reveal: false, animated: false)
        return true
    }

    /// Picks up windows that appeared or vanished without telling us
    /// (Space switches, apps that skip notifications).
    public func rescan() {
        for (id, w) in windows where !w.exists { drop(id) }
        // Windows the system no longer lists for this Space step out of the
        // strip; ones that came back return to their old place.
        // The platform hands out a fresh handle each time: compare windows,
        // not handles.
        let listed = observed.flatMap { platform.windows(of: $0) }
        func isListed(_ w: ManagedWindow) -> Bool { listed.contains { $0.isSame(w) } }
        for (id, w) in windows where !isListed(w) && elsewhere[id] == nil && platform.isResponsive(w.pid) {
            guard let key = stripKey(of: id), let strip = strips[key], let (c, _) = strip.locate(id) else { continue }
            elsewhere[id] = (key, c, strip.columns[c].width)
            note("\(w.title) is on another Space")
            strips[key]?.remove(id)
            applied[id] = nil
            shiftTweens[id] = nil
        }
        for (id, place) in elsewhere.sorted(by: { $0.value.index < $1.value.index }) {
            guard let w = windows[id], isListed(w) else { continue }
            elsewhere[id] = nil
            note("\(w.title) is back from another Space")
            let key = displays.contains { $0.id == place.display } ? place.display : (displays.first?.id ?? place.display)
            var strip = strips[key] ?? Strip()
            strip.insert(id, width: place.width, at: min(place.index, strip.columns.count), focus: false)
            strips[key] = strip
        }
        // Windows coming back (a Space switch) keep their on-screen order
        // and don't take focus; the window you're in gets it afterwards.
        for pid in observed {
            for window in platform.windows(of: pid) { adopt(window, initial: true) }
        }
        if let front = platform.frontmostPID { appActivated(front) }
        layoutAll(reveal: true)
    }

    /// Displays were added, removed or rearranged.
    public func screensChanged() {
        guard started else { return }
        let old = strips
        let front = activeDisplayID.flatMap { old[$0]?.focusedWindow }
        // Merge in the order the displays were arranged, not dictionary order.
        let leftToRight = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, Double($0.frame.minX)) })
        // Mid lid-close or wake macOS can briefly report no displays: keep
        // everything as it is and look again.
        let current = platform.currentDisplays()
        guard !current.isEmpty else {
            platform.after(1) { [weak self] in self?.screensChanged() }
            return
        }
        ignoreEditsUntil = platform.now + 1.5
        let oldDisplays = displays
        displays = current
        strips = [:]
        zoomed.removeAll()
        // Strips are merged and split anew: older arrangements no longer apply.
        history.removeAll()
        let fallback = displays.first?.id
        for (key, strip) in old.sorted(by: { (leftToRight[$0.key] ?? 0, $0.key) < (leftToRight[$1.key] ?? 0, $1.key) }) {
            // The same display can come back under a new ID (docks, sleep).
            let uuid = oldDisplays.first { $0.id == key }?.uuid
            var target = displays.first { $0.id == key }?.id ?? displays.first { $0.uuid == uuid }?.id
            if target == nil, let uuid {
                // Gone: its windows join another display until it returns.
                for (c, column) in strip.columns.enumerated() {
                    for id in column.windows { homes[id] = (uuid, c, column.width) }
                }
                target = fallback
            }
            guard let target else { continue }
            if strips[target] == nil {
                strips[target] = strip
            } else {
                for column in strip.columns { strips[target]?.columns.append(column) }
            }
        }
        // A display that came back takes its windows home, in their old order.
        for display in displays {
            let returning = homes.filter { $0.value.uuid == display.uuid }.sorted { $0.value.index < $1.value.index }
            for (id, place) in returning {
                homes[id] = nil
                guard let key = stripKey(of: id), key != display.id else { continue }
                strips[key]?.remove(id)
                var strip = strips[display.id] ?? Strip()
                strip.insert(id, width: place.width, at: min(place.index, strip.columns.count), focus: false)
                strips[display.id] = strip
            }
        }
        // The window you're working in stays focused wherever it landed.
        if let front, let key = stripKey(of: front) {
            strips[key]?.focus(window: front)
            activeDisplayID = key
        }
        applied.removeAll()
        stopMotion()
        layoutAll(reveal: true)
    }

    // MARK: Layout

    private var activeDisplay: Display? {
        if let key = activeDisplayID, let d = displays.first(where: { $0.id == key }) { return d }
        let mouse = platform.mouseLocation
        return displays.first { $0.frame.contains(mouse) } ?? displays.first
    }

    private func display(containing frame: CGRect) -> Display? {
        let center = CGPoint(x: frame.midX, y: frame.minY + 20)
        return displays.first { $0.frame.contains(center) }
            ?? displays.max { $0.frame.intersection(frame).width < $1.frame.intersection(frame).width }
    }

    private func stripKey(of id: WindowID) -> CGDirectDisplayID? {
        strips.first { $0.value.contains(id) }?.key
    }

    public func layoutAll(reveal: Bool) {
        for display in displays { layout(display.id, reveal: reveal) }
        host.engineChanged()
    }

    /// Brings the strip to its new state: scrolls to reveal the focused
    /// column and, when animating, glides there instead of jumping.
    private func layout(_ key: CGDirectDisplayID, reveal: Bool, animated: Bool = true, alignLeft column: Int? = nil) {
        guard canMove, let display = displays.first(where: { $0.id == key }), var strip = strips[key] else { return }
        if strip.isEmpty { zoomed.remove(key) }
        let vw = Double(display.visible.width)
        let animate = animated && settings.animate && dragging != key
        let now = platform.now
        let duration = settings.animationDuration
        if animate {
            // Windows that changed place (reorder, width, close) glide over
            // from where they were on screen.
            let before = placements(strip, on: display)
            // Slivers at the left edge are placed by their real width in
            // render, not their slot: they don't glide.
            let peekEdge = display.visible.minX + CGFloat(options.effectivePeek)
            for (id, p) in before where !p.hidden && p.frame.maxX > peekEdge + 0.5 {
                guard let old = applied[id], old.intersects(display.visible), p.frame.intersects(display.visible),
                      abs(old.minY - p.frame.minY) < 1 else { continue }
                let d = Double(old.minX - p.frame.minX)
                if abs(d) > 1 { shiftTweens[id] = ShiftTween(from: d, start: now, duration: duration) }
            }
        }
        note("layout at \(String(format: "%.2f", platform.now)) focus \(strip.focus) of \(strip.columns.count)")
        enforceMinimumWidths(&strip, viewportWidth: vw)
        let from = strip.offset
        let running = offsetTweens[key]
        if let running {
            // Judge the reveal from where the glide is heading, not from
            // where it happens to be this frame.
            strip.offset = running.to
        }
        var aligned = false
        if let column, strip.columns.indices.contains(column),
           let span = Layout.onScreen(strip, viewportWidth: vw, options: options).dropFirst(column).first {
            // Scroll so this column starts at the left edge of the visible area,
            // as long as that still shows the focused column.
            var trial = strip
            trial.offset += span.x - options.gap
            Layout.settle(&trial, viewportWidth: vw, options: options)
            let all = Layout.onScreen(trial, viewportWidth: vw, options: options)
            if all.indices.contains(trial.focus), all[trial.focus].x - options.gap >= -0.5,
               all[trial.focus].x + all[trial.focus].width + options.gap <= vw + 0.5 || column == trial.focus {
                strip = trial
                aligned = true
            }
        }
        if !aligned, reveal { Layout.reveal(&strip, viewportWidth: vw, options: options) }
        let period: Double? = Layout.loops(strip, viewportWidth: vw, options: options)
            ? Layout.stripWidth(strip, viewportWidth: vw, gap: options.gap) - options.gap : nil
        if let running, abs(Motion.delta(from: running.to, to: strip.offset, period: period)) < 1 {
            strip.offset = from          // same destination: let the glide carry on
        } else if animate, abs(Motion.delta(from: from, to: strip.offset, period: period)) > 0.5 {
            let to = from + Motion.delta(from: from, to: strip.offset, period: period)
            offsetTweens[key] = OffsetTween(from: from, to: to, start: now, duration: duration,
                                            focusOnEnd: running?.focusOnEnd ?? false)
            strip.offset = from
        } else {
            offsetTweens[key] = nil
        }
        strips[key] = strip
        render(key)
        if !offsetTweens.isEmpty || !shiftTweens.isEmpty { startTicker() }
    }

    /// Where every window of a strip goes; in zoom, the focused window takes
    /// the whole screen and the others are parked.
    private func placements(_ strip: Strip, on display: Display) -> [WindowID: Placement] {
        var result = Layout.placements(
            strip, viewport: display.visible, options: options,
            blockedLeft: display.blockedLeft, blockedRight: display.blockedRight,
            parkY: platform.parkY, minimumHeights: minimumHeight)
        guard zoomed.contains(display.id), let focus = strip.focusedWindow else { return result }
        for id in result.keys {
            if id == focus {
                result[id]?.frame = display.visible
                result[id]?.hidden = false
            } else {
                result[id]?.frame.origin.y = CGFloat(platform.parkY)
                result[id]?.hidden = true
            }
        }
        return result
    }

    /// Columns holding a window that won't shrink below some width stay at
    /// least that wide, wherever the window moves.
    private func enforceMinimumWidths(_ strip: inout Strip, viewportWidth vw: Double) {
        guard !minimumWidth.isEmpty else { return }
        for c in strip.columns.indices {
            let widest = strip.columns[c].windows.compactMap { minimumWidth[$0] }.max() ?? 0
            guard widest > 0 else { continue }
            let needed = min(1, (widest + options.gap) / (vw - options.gap) + 0.0005)
            if strip.columns[c].width < needed { strip.columns[c].width = needed }
        }
    }

    /// Puts every window of one strip where it belongs right now.
    private func render(_ key: CGDirectDisplayID, notify: Bool = true) {
        guard canMove, let display = displays.first(where: { $0.id == key }), let strip = strips[key] else { return }
        var placements = placements(strip, on: display)
        let now = platform.now
        for (id, tween) in shiftTweens {
            guard var p = placements[id], !p.hidden else { continue }
            let t = (now - tween.start) / tween.duration
            p.frame.origin.x += tween.from * (1 - Motion.easeOut(t))
            placements[id] = p
        }
        // Parked windows have a slot too: they must still learn that an app
        // won't shrink to it, before they come back on screen.
        for (id, p) in placements { slots[id] = p.frame.size }
        let peekEdge = display.visible.minX + CGFloat(options.effectivePeek)
        let leftPeek = placements.filter { !$0.value.hidden && $0.value.frame.maxX <= peekEdge + 0.5 }.map(\.key)
        // Windows that round sizes up get asked for a little less, so they
        // end up inside their slot.
        for (id, r) in rounding {
            guard var p = placements[id], !p.hidden else { continue }
            // Never below what the window is known to accept.
            p.frame.size.width = max(p.frame.width - r.width, CGFloat(minimumWidth[id] ?? 0))
            p.frame.size.height = max(p.frame.height - r.height, CGFloat(minimumHeight[id] ?? 0))
            placements[id] = p
        }
        // Ask for the size an app is known to settle on instead.
        var settled: Set<WindowID> = []
        for (id, pref) in preferred {
            guard var p = placements[id], !p.hidden, abs(p.frame.width - pref.asked.width) < 1,
                  abs(p.frame.height - pref.asked.height) < 1 else { continue }
            p.frame.size = pref.got
            placements[id] = p
            settled.insert(id)
        }
        // A zoomed window that won't fill the screen (a maximum size, whole
        // rows) sits in the middle of it.
        if zoomed.contains(key), let focus = strip.focusedWindow, settled.contains(focus), var p = placements[focus] {
            p.frame.origin = CGPoint(x: display.visible.midX - p.frame.width / 2, y: display.visible.midY - p.frame.height / 2)
            placements[focus] = p
        }
        // Windows peeking at the left edge show their right edge, so place
        // them by the width they will really have. Narrower than the column
        // (Terminal settling on whole characters), they would land wholly off
        // screen, and macOS pulls such a window back 40 pt over its
        // neighbour; wider (a full-width window above its minimum), they
        // would show more than the peek.
        for id in leftPeek {
            guard var p = placements[id] else { continue }
            if rounding[id] != nil, !settled.contains(id) {
                // Asked for a little less than its column, it may land at
                // any width up to the column: no width to place a sliver by,
                // so it waits out of sight until its size is known.
                p.frame.origin.y = CGFloat(platform.parkY)
                p.hidden = true
            } else {
                p.frame.origin.x = peekEdge - max(p.frame.width, CGFloat(minimumWidth[id] ?? 0))
            }
            placements[id] = p
        }
        // Never pull a window out from under the user's mouse mid-drag.
        if platform.mouseDown {
            for id in userEditTimers.keys { placements[id] = nil }
        }
        apply(placements, in: display)
        if notify { host.engineChanged() }
    }

    private func startTicker() {
        guard ticker == nil else { return }
        ticker = platform.after(1.0 / 120) { [weak self] in
            self?.ticker = nil
            self?.tick()
        }
    }

    private func tick() {
        let now = platform.now
        var keys = Set<CGDirectDisplayID>()
        for (key, tween) in offsetTweens {
            guard var strip = strips[key], let display = displays.first(where: { $0.id == key }) else {
                offsetTweens[key] = nil
                continue
            }
            let t = (now - tween.start) / tween.duration
            strip.offset = tween.from + (tween.to - tween.from) * Motion.easeOut(t)
            if t >= 1 {
                strip.offset = tween.to
                Layout.settle(&strip, viewportWidth: Double(display.visible.width), options: options, clamped: false)
                offsetTweens[key] = nil
            }
            strips[key] = strip
            keys.insert(key)
            if t >= 1, tween.focusOnEnd, let id = strip.focusedWindow { focusWindow(id) }
        }
        for (id, tween) in shiftTweens {
            if now - tween.start >= tween.duration { shiftTweens[id] = nil }
            if let key = stripKey(of: id) { keys.insert(key) }
        }
        let done = offsetTweens.isEmpty && shiftTweens.isEmpty
        for key in keys { render(key, notify: done) }
        if done {
            restoreEnhanced()
        } else {
            startTicker()
        }
    }

    private func stopMotion() {
        offsetTweens.removeAll()
        shiftTweens.removeAll()
        ticker?.cancel()
        ticker = nil
        dragging = nil
        restoreEnhanced()
    }

    /// Apps whose Enhanced User Interface we switched off for a glide.
    private var enhancedOff: Set<pid_t> = []
    private var enhancedChecked: Set<pid_t> = []

    private func restoreEnhanced() {
        for pid in enhancedOff { platform.setEnhancedUI(pid, true) }
        enhancedOff = []
        enhancedChecked = []
    }

    private func apply(_ placements: [WindowID: Placement], in display: Display) {
        let changed = placements.filter { applied[$0.key] != $0.value.frame }
        guard !changed.isEmpty else { return }
        // Apps with Enhanced User Interface on (Chromium, Electron) animate
        // every move themselves; switch it off while we move them. During a
        // glide each app is checked once and restored when the glide ends.
        for pid in Set(changed.keys.compactMap { windows[$0]?.pid }) where enhancedChecked.insert(pid).inserted {
            if platform.enhancedUI(pid) {
                platform.setEnhancedUI(pid, false)
                enhancedOff.insert(pid)
            }
        }
        let now = platform.now
        var suspects: [WindowID] = []
        for (id, placement) in changed {
            // A window coming back from being parked may have refused the
            // size it was given while away: read its real frame.
            let known = parkedLast.contains(id) && !placement.hidden ? nil : applied[id]
            if placement.hidden { parkedLast.insert(id) } else { parkedLast.remove(id) }
            if let actual = windows[id]?.setFrame(placement.frame, known: known), !placement.hidden,
               actual.width > placement.frame.width + 1 || actual.height > placement.frame.height + 1 {
                suspects.append(id)
            }
            if applied[id]?.size != placement.frame.size { appliedAt[id] = now }
            applied[id] = placement.frame
        }
        stats.frameSets += changed.count
        stats.maxFrameSetsPerRender = max(stats.maxFrameSetsPerRender, changed.count)
        if ticker == nil, dragging == nil { restoreEnhanced() }
        for id in suspects { startNegotiation(id) }
        // Keep the crash record current with where windows now are.
        if ticker == nil { originalsChanged() }
    }

    /// A window that rounds its size up and landed inside its slot is as
    /// good as asked.
    private func roundedInSlot(_ actual: CGRect, _ id: WindowID) -> Bool {
        guard rounding[id] != nil, let ours = applied[id], let slot = slots[id],
              abs(actual.minX - ours.minX) < 2, abs(actual.minY - ours.minY) < 2 else { return false }
        return actual.width > ours.width - 2 && actual.width <= slot.width + 1
            && actual.height > ours.height - 2 && actual.height <= slot.height + 1
    }

    private func startNegotiation(_ id: WindowID, after delay: Double? = nil) {
        guard negotiating[id] == nil else { return }
        negotiating[id] = platform.after(delay ?? settleTime) { [weak self] in
            self?.negotiating[id] = nil
            self?.negotiate(id)
        }
    }

    /// A window is bigger than its slot. It is a minimum size (the app
    /// won't go lower), rounding (sizes in whole rows and columns) or lag
    /// (the app hasn't applied the size yet). Lag passes by itself, so wait
    /// until the app has had time and the size has held still for a look
    /// or two. Then try asking for less: if it lands inside, it was
    /// rounding; if it stays as big, it is the minimum.
    private func negotiate(_ id: WindowID) {
        guard let w = windows[id], let frame = w.frame, let slot = slots[id], applied[id] != nil,
              let key = stripKey(of: id), let display = displays.first(where: { $0.id == key }) else { return }
        // The user is changing it: that size is theirs, not a refusal.
        // Settling the edit lays it out again.
        if userTouched.contains(id) { return }
        let overW = Double(frame.width - slot.width), overH = Double(frame.height - slot.height)
        guard overW > 1 || overH > 1 else { return }
        // Still taking in a request: look again once it has had its time.
        let now = platform.now
        if let at = appliedAt[id], now - at < settleTime {
            startNegotiation(id, after: settleTime - (now - at) + 0.01)
            return
        }
        guard let seen = lookedAt[id], seen.size == frame.size, seen.time > (appliedAt[id] ?? 0) else {
            lookedAt[id] = (frame.size, now)
            startNegotiation(id)
            return
        }
        lookedAt[id] = nil
        note("negotiate \(w.title): slot \(Int(slot.width))x\(Int(slot.height)), stays \(Int(frame.width))x\(Int(frame.height))")
        var refused: [WindowID: Double] = [:]
        var relayout = false
        var r = rounding[id] ?? .zero
        if overW > 1, Double(frame.width) > (minimumWidth[id] ?? -9) + 1 {
            if r.width == 0, overW <= roundingLimit {
                r.width = CGFloat(roundingLimit)
            } else {
                r.width = 0
                refused[id] = Double(frame.width)
            }
            relayout = true
        }
        if overH > 1, Double(frame.height) > (minimumHeight[id] ?? -9) + 1 {
            if r.height == 0, overH <= roundingLimit {
                r.height = CGFloat(roundingLimit)
            } else {
                r.height = 0
                minimumHeight[id] = Double(frame.height)
            }
            relayout = true
        }
        // Nothing new to learn: the screen is smaller than the window's
        // minimum. Accept its size instead of asking again.
        guard relayout else {
            applied[id] = frame
            return
        }
        rounding[id] = r
        if !refused.isEmpty { widen(refused, in: display) } else { layout(key, reveal: true) }
    }

    /// An app won't shrink to its column: widen the column to the window's
    /// minimum so it doesn't spill over its neighbour.
    private func widen(_ refused: [WindowID: Double], in display: Display) {
        guard var strip = strips[display.id] else { return }
        let vw = Double(display.visible.width)
        for (id, width) in refused {
            minimumWidth[id] = width
            guard let (c, _) = strip.locate(id) else { continue }
            let needed = (width + options.gap) / (vw - options.gap) + 0.0005
            if strip.columns[c].width < needed { strip.columns[c].width = min(1, needed) }
        }
        strips[display.id] = strip
        layout(display.id, reveal: true)
    }

    private func scheduleRender(_ key: CGDirectDisplayID) {
        guard scheduledRender.insert(key).inserted else { return }
        platform.after(1.0 / 120) { [weak self] in
            self?.scheduledRender.remove(key)
            self?.render(key)
        }
    }

    // MARK: Actions

    public func perform(_ action: Action) {
        switch action {
        case .overview: host.toggleOverview(); return
        case .cheatSheet: host.toggleCheatSheet(); return
        case .togglePaused: setPaused(!paused); return
        case .setting(let setting): changeSetting(setting); return
        case .openProject(let n):
            if host.projects.indices.contains(n - 1) { open(host.projects[n - 1]) }
            return
        case .toggleFloat: toggleFloat(); return
        case .sendToNextDisplay: sendToNextDisplay(); return
        default: break
        }
        guard canMove, let display = activeDisplay, var strip = strips[display.id] else { return }
        switch action {
        case .toggleZoom:
            if zoomed.remove(display.id) == nil, strip.focusedWindow != nil { zoomed.insert(display.id) }
        case .focusLeft, .focusRight, .focusUp, .focusDown, .focusFirst, .focusLast, .focusColumn: break
        default: zoomed.remove(display.id)
        }
        let profile = settings.profile(for: display.displayClass)
        let vw = Double(display.visible.width)
        var reveal = true
        var alignLeft: Int?
        let before = strip
        switch action {
        case .focusLeft: strip.focusColumn(by: -1, wrap: options.loop)
        case .focusRight: strip.focusColumn(by: 1, wrap: options.loop)
        case .focusUp: strip.focusRow(by: -1)
        case .focusDown: strip.focusRow(by: 1)
        case .focusFirst: strip.focusColumn(at: 0)
        case .focusLast: strip.focusColumn(at: strip.columns.count - 1)
        case .focusColumn(let n): strip.focusColumn(at: n - 1)
        case .moveLeft: strip.moveColumn(by: -1, wrap: options.loop)
        case .moveRight: strip.moveColumn(by: 1, wrap: options.loop)
        case .moveUp: strip.moveRow(by: -1)
        case .moveDown: strip.moveRow(by: 1)
        case .cycleWidth: strip.cycleWidth(presets: profile.presets)
        case .cycleWidthBack: strip.cycleWidth(presets: profile.presets, backwards: true)
        case .sideBySide:
            if let left = strip.sideBySide(width: 0.5) { alignLeft = left }
        case .fullWidth:
            guard let id = strip.focusedWindow else { break }
            let current = strip.columns[strip.focus].width
            if current >= 0.999, let previous = previousWidth[id] {
                strip.setWidth(previous)
            } else {
                previousWidth[id] = current
                strip.setWidth(1.0)
            }
        case .center:
            Layout.center(&strip, viewportWidth: vw, options: options)
            reveal = false
            // Glide to the centred offset rather than jumping.
            if let current = strips[display.id]?.offset, settings.animate {
                let to = strip.offset
                strip.offset = current
                offsetTweens[display.id] = OffsetTween(from: current, to: current + Motion.delta(
                    from: current, to: to,
                    period: Layout.loops(strip, viewportWidth: vw, options: options)
                        ? Layout.stripWidth(strip, viewportWidth: vw, gap: options.gap) - options.gap : nil),
                    start: platform.now, duration: settings.animationDuration, focusOnEnd: false)
            }
        case .tidy: strip.setAllWidths(profile.initial)
        case .toggleLink: strip.toggleLink()
        case .stackLeft: strip.stack(into: -1)
        case .stackRight: strip.stack(into: 1)
        case .popOut: strip.popOut()
        case .toggleTabbed: strip.toggleMode()
        case .undo: if let old = undone(on: display.id, current: strip) { strip = old }
        default: break
        }
        strips[display.id] = strip
        if action != .undo, action.group != "Focus" { remember(before, on: display.id) }
        layout(display.id, reveal: reveal, alignLeft: alignLeft)
        if let id = strip.focusedWindow { focusWindow(id) }
    }

    /// A Settings option changed by shortcut: the host saves it and says what
    /// changed; the layout follows at once.
    private func changeSetting(_ setting: SettingAction) {
        var context = SettingContext(displayClass: activeDisplay?.displayClass)
        context.bundleID = frontWindowID().flatMap { windows[$0]?.bundleID }
        host.change(setting, context: context)
        settingsChanged()
    }

    private func frontWindowID() -> WindowID? {
        guard let pid = platform.frontmostPID, observed.contains(pid),
              let window = platform.focusedWindow(of: pid) else { return nil }
        return id(of: window)
    }

    private func toggleFloat() {
        guard canMove, let display = activeDisplay else { return }
        if let id = frontWindowID(), floating.contains(id) {
            floating.remove(id)
            let home = windows[id]?.frame.flatMap { self.display(containing: $0) } ?? display
            let width = settings.profile(for: home.displayClass).initial
            strips[home.id, default: Strip()].insert(id, width: width)
            activeDisplayID = home.id
            layout(home.id, reveal: true)
            focusWindow(id)
            return
        }
        guard let id = frontWindowID(), let key = stripKey(of: id) else { return }
        strips[key]?.remove(id)
        floating.insert(id)
        // Back to the size and place it had before Hindola, if that's on this
        // display; otherwise centred at a comfortable size.
        let v = display.visible
        if let before = original[id], v.intersection(before).width > before.width * 0.8 {
            windows[id]?.setFrame(before, known: nil)
        } else {
            let w = min(applied[id]?.width ?? v.width * 0.5, v.width * 0.6)
            let h = min(applied[id]?.height ?? v.height * 0.7, v.height * 0.8)
            windows[id]?.setFrame(CGRect(x: v.midX - w / 2, y: v.midY - h / 2, width: w, height: h), known: nil)
        }
        applied[id] = nil
        layout(key, reveal: true)
        focusWindow(id)
    }

    private func sendToNextDisplay() {
        guard canMove, displays.count > 1, let display = activeDisplay,
              let id = strips[display.id]?.focusedWindow,
              let index = displays.firstIndex(where: { $0.id == display.id }) else { return }
        let next = displays[(index + 1) % displays.count]
        let width = strips[display.id].flatMap { s in s.locate(id).map { s.columns[$0.column].width } }
            ?? settings.profile(for: next.displayClass).initial
        strips[display.id]?.remove(id)
        strips[next.id, default: Strip()].insert(id, width: width)
        activeDisplayID = next.id
        applied[id] = nil
        layoutAll(reveal: true)
        focusWindow(id)
    }

    // MARK: Scrolling

    /// Height of the band at the top of a window that a sideways swipe
    /// scrolls: the title bar, not the tab bars and toolbars below it.
    public static let titleBarHeight: CGFloat = 28

    /// Title-bar bands of tiled windows, for a quick check off the main
    /// thread before asking `isOverTitleBar`.
    public func titleBarBands() -> [CGRect] {
        guard canMove else { return [] }
        return applied.compactMap { id, frame in
            floating.contains(id) ? nil : CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: Self.titleBarHeight)
        }
    }

    /// The pointer is over the title bar of a tiled window, and nothing
    /// else (a dialog, another app, the overview) is drawn on top of it.
    public func isOverTitleBar(_ point: CGPoint) -> Bool {
        guard canMove, !host.overviewOpen,
              let hit = applied.first(where: { id, frame in
                  !floating.contains(id) && frame.contains(point) && point.y - frame.minY < Self.titleBarHeight
              }), let pid = windows[hit.key]?.pid else { return false }
        return platform.topmostPID(at: point) == pid
    }

    /// A swipe lost its ending (the event tap was interrupted).
    public func dragCancelled() {
        guard dragging != nil else { return }
        dragEnded()
    }

    /// A swipe starts: the strip under the pointer follows the fingers.
    @discardableResult
    public func dragBegan(at point: CGPoint) -> Bool {
        guard canMove, let display = displays.first(where: { $0.frame.contains(point) }) ?? activeDisplay,
              strips[display.id]?.isEmpty == false else { return false }
        dragging = display.id
        dragSamples = []
        zoomed.remove(display.id)
        offsetTweens[display.id] = nil
        activeDisplayID = display.id
        return true
    }

    public func dragMoved(by delta: Double) {
        guard let key = dragging, var strip = strips[key], let display = displays.first(where: { $0.id == key }) else { return }
        let vw = Double(display.visible.width)
        let d = delta * settings.scrollSpeed
        if Layout.loops(strip, viewportWidth: vw, options: options) {
            strip.offset += d
        } else {
            // Past either end the strip resists, then springs back on release.
            let end = max(0, Layout.stripWidth(strip, viewportWidth: vw, gap: options.gap) - vw)
            let next = strip.offset + d
            strip.offset = (next < 0 || next > end) ? strip.offset + d * 0.35 : next
            strip.offset = min(max(strip.offset, -vw / 3), end + vw / 3)
        }
        dragSamples.append((platform.now, d))
        if dragSamples.count > 30 { dragSamples.removeFirst(dragSamples.count - 30) }
        strips[key] = strip
        scheduleRender(key)
    }

    /// The fingers lift: the strip carries on at their speed, slows down and
    /// comes to rest on the window nearest where it would stop.
    public func dragEnded() {
        guard let key = dragging, var strip = strips[key], let display = displays.first(where: { $0.id == key }) else {
            dragging = nil
            return
        }
        dragging = nil
        let velocity = Motion.velocity(dragSamples, now: platform.now)
        dragSamples = []
        guard let rest = Motion.settle(strip, viewportWidth: Double(display.visible.width), options: options,
                                       velocity: velocity, coast: settings.coast) else { return }
        strip.focusColumn(at: rest.column)
        strips[key] = strip
        if settings.animate {
            let duration = Motion.duration(distance: rest.offset - strip.offset, velocity: velocity)
            offsetTweens[key] = OffsetTween(from: strip.offset, to: rest.offset, start: platform.now,
                                            duration: duration, focusOnEnd: true)
            startTicker()
        } else {
            strips[key]?.offset = rest.offset
            render(key)
            if let id = strip.focusedWindow { focusWindow(id) }
        }
    }

    /// Mouse wheel notches (no gesture phases): scroll, then settle once the
    /// wheel goes quiet.
    public func wheel(by delta: Double, at point: CGPoint) {
        if dragging == nil, !dragBegan(at: point) { return }
        dragMoved(by: delta)
        wheelIdle?.cancel()
        wheelIdle = platform.after(0.18) { [weak self] in self?.dragEnded() }
    }

    // MARK: Projects

    private func info(_ id: WindowID) -> WindowInfo? {
        guard let w = windows[id], let bundleID = w.bundleID else { return nil }
        return WindowInfo(id: id, bundleID: bundleID, title: host.titleKey(w.title))
    }

    private func capture(name: String, strip: Strip) -> Project {
        ProjectMatcher.capture(name: name, strip: strip, info: info) { [platform] bundleID in
            platform.appName(bundleID: bundleID)
        }
    }

    /// The strip on the active display, as a new project.
    public func captureCurrent(name: String) -> Project? {
        guard let display = activeDisplay, let strip = strips[display.id], !strip.isEmpty else { return nil }
        return capture(name: name, strip: strip)
    }

    /// Launches what's missing and lays the project out on the active display.
    public func open(_ project: Project) {
        guard canMove, let display = activeDisplay else { return }
        activeDisplayID = display.id
        pendingProject = (project, display.id, platform.now + 20)
        let matched = ProjectMatcher.match(project, windows: windows.keys.sorted().compactMap(info))
        let missing = Set(project.slots.indices.filter { matched[$0] == nil }.map { project.slots[$0].bundleID })
        for bundleID in missing { platform.launch(bundleID: bundleID) }
        arrange(project, on: display.id, replacing: false)
    }

    /// A window opened while a project is still launching: place it if the
    /// project is waiting for that app, and leave every other window alone.
    private func continuePendingProject(newWindowOf bundleID: String) {
        guard let pending = pendingProject else { return }
        if platform.now > pending.until { pendingProject = nil; return }
        guard pending.project.bundleIDs.contains(bundleID) else { return }
        arrange(pending.project, on: pending.key, replacing: false)
    }

    /// Gathers the project's windows into consecutive columns. With
    /// `replacing`, they go first and everything else follows (session
    /// restore); otherwise they're inserted after the focused column.
    private func arrange(_ project: Project, on key: CGDirectDisplayID, replacing: Bool, quietly: Bool = false) {
        let candidates = windows.keys.sorted().filter { !floating.contains($0) && !parked.contains($0) && elsewhere[$0] == nil }
        let matched = ProjectMatcher.match(project, windows: candidates.compactMap(info))
        let columns = ProjectMatcher.columns(project, matched: matched)
        guard !columns.isEmpty else { return }
        let keepFocus = strips[key]?.focusedWindow
        let ids = Set(columns.flatMap(\.windows))
        for k in strips.keys { for id in ids { strips[k]?.remove(id) } }
        var strip = strips[key] ?? Strip()
        let at = replacing ? 0 : (strip.isEmpty ? 0 : strip.focus + 1)
        strip.columns.insert(contentsOf: columns, at: at)
        strip.focus = at
        // Restoring the saved order happens quietly in the background:
        // whatever you're working in keeps focus.
        if quietly, let keepFocus, strip.contains(keepFocus) { strip.focus(window: keepFocus) }
        strips[key] = strip
        // The window you're in keeps focus even if the saved order moved it to another display.
        if quietly, let front = frontWindowID(), let k = stripKey(of: front) {
            strips[k]?.focus(window: front)
            activeDisplayID = k
        }
        if !quietly, matched.count == project.slots.count { pendingProject = nil }
        if !quietly { activeDisplayID = key }
        // Recalling a project starts it at the left edge of the visible area,
        // so all of it shows when it fits, whatever the scroll was before.
        if quietly { layoutAll(reveal: true) } else {
            for display in displays { layout(display.id, reveal: true, alignLeft: display.id == key ? at : nil) }
            host.engineChanged()
        }
        if !replacing, let id = strip.focusedWindow { focusWindow(id) }
    }

    // MARK: Overview

    public struct OverviewColumn: Identifiable {
        public struct Entry: Identifiable {
            public let id: WindowID
            public let pid: pid_t
            public let title: String
            public let active: Bool
            /// On-screen frame (Accessibility coordinates), to find the
            /// window for a preview.
            public let frame: CGRect?
        }
        public let id: Int
        public let width: Double
        public let tabbed: Bool
        public let linked: Bool
        public let entries: [Entry]
    }

    public func overviewColumns() -> (columns: [OverviewColumn], focus: Int, display: String) {
        guard let display = activeDisplay, let strip = strips[display.id] else { return ([], 0, "") }
        let columns = strip.columns.enumerated().map { index, column in
            OverviewColumn(id: index, width: column.width, tabbed: column.mode == .tabbed, linked: column.linked,
                           entries: column.windows.enumerated().map { row, id in
                .init(id: id, pid: windows[id]?.pid ?? 0, title: windows[id]?.title ?? "",
                      active: row == column.active, frame: windows[id]?.frame)
            })
        }
        return (columns, strip.focus, display.name)
    }

    /// The active display's strip as it sits on screen, for the position
    /// indicator: column spans relative to the left edge of the visible
    /// area, the visible width, the focused column and the visible area
    /// (Accessibility coordinates).
    public func stripMap() -> (columns: [(x: Double, width: Double)], viewport: Double, focus: Int, display: CGRect)? {
        guard canMove, let display = activeDisplay, let strip = strips[display.id], !strip.isEmpty else { return nil }
        let vw = Double(display.visible.width)
        return (Layout.onScreen(strip, viewportWidth: vw, options: options), vw, strip.focus, display.visible)
    }

    public func overviewFocus(column: Int) {
        guard let display = activeDisplay else { return }
        strips[display.id]?.focusColumn(at: column)
        layout(display.id, reveal: true)
        if let id = strips[display.id]?.focusedWindow { focusWindow(id) }
    }

    /// Moves a column (and anything linked to it) one place; returns where
    /// it went.
    public func overviewMove(column: Int, by delta: Int) -> Int {
        guard let display = activeDisplay, var strip = strips[display.id] else { return column }
        strip.focusColumn(at: column)
        strip.moveColumn(by: delta, wrap: options.loop)
        if let before = strips[display.id] { strips[display.id] = strip; remember(before, on: display.id) }
        layout(display.id, reveal: true)
        return strip.focus
    }

    // MARK: Focus border

    /// Frame of the focused tiled window (Accessibility coordinates).
    public func focusedFrame() -> CGRect? {
        guard canMove, let key = activeDisplayID ?? activeDisplay?.id, let id = strips[key]?.focusedWindow,
              let frame = applied[id], frontWindowID() == id else { return nil }
        return frame
    }

    public var managedCount: Int { strips.values.reduce(0) { $0 + $1.windowIDs.count } }

    // MARK: Inspection (simulator and tests)

    public struct Snapshot {
        public var strips: [CGDirectDisplayID: Strip]
        public var displays: [Display]
        public var tracked: [WindowID: ManagedWindow]
        public var floating: Set<WindowID>
        public var parked: Set<WindowID>
        public var original: [WindowID: CGRect]
        public var zoomed: Set<CGDirectDisplayID>
        public var moving: Bool
        public var dragging: Bool
    }

    public func snapshot() -> Snapshot {
        Snapshot(strips: strips, displays: displays, tracked: windows, floating: floating, parked: parked,
                 original: original, zoomed: zoomed, moving: ticker != nil || !offsetTweens.isEmpty || !shiftTweens.isEmpty,
                 dragging: dragging != nil)
    }
}

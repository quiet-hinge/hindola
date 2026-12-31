import CoreGraphics
import Foundation
import HindolaCore
import HindolaEngine

/// The engine's view of a simulated Mac.
final class SimPlatform: Platform {
    let world: World

    init(world: World) { self.world = world }

    var now: Double { world.now }
    func after(_ delay: Double, _ work: @escaping () -> Void) -> Cancellable { world.after(delay, work) }
    func currentDisplays() -> [Display] { world.displays }
    var parkY: Double { world.parkY }
    var mouseLocation: CGPoint { world.mouse }
    var mouseDown: Bool { world.mouseDown }
    var lastMouseUp: MouseUp? { world.lastMouseUp }
    var frontmostPID: pid_t? { world.frontmost?.pid }
    var trusted: Bool { true }
    var ownPID: pid_t { 1 }
    var ownBundlePrefixes: [String] { ["com.avisekdas.hindola", "org.sparkle-project."] }

    func runningApps() -> [AppRef] {
        world.apps.map { AppRef(pid: $0.pid, bundleID: $0.bundleID, name: $0.name, regular: true) }
    }

    func observe(_ pid: pid_t, _ handler: @escaping (AppEvent) -> Void) -> Bool {
        guard let app = world.apps.first(where: { $0.pid == pid }) else { return false }
        app.observeAttempts += 1
        guard app.observeAttempts > app.quirks.slowStart else { return false }
        // Events carry fresh handles too, as Accessibility notifications do.
        app.handler = { event in
            func h(_ w: ManagedWindow) -> ManagedWindow { World.unwrap(w).map { World.Handle($0) } ?? w }
            switch event {
            case .created(let w): handler(.created(h(w)))
            case .destroyed(let w): handler(.destroyed(h(w)))
            case .focused(let w): handler(.focused(h(w)))
            case .moved(let w): handler(.moved(h(w)))
            case .resized(let w): handler(.resized(h(w)))
            case .minimized(let w): handler(.minimized(h(w)))
            case .restored(let w): handler(.restored(h(w)))
            case .hidden, .shown: handler(event)
            }
        }
        return true
    }

    func stopObserving(_ pid: pid_t) {
        world.apps.first { $0.pid == pid }?.handler = nil
    }

    func windows(of pid: pid_t) -> [ManagedWindow] {
        (world.apps.first { $0.pid == pid }?.windows.filter { $0.space == world.listedSpace } ?? []).map { World.Handle($0) }
    }

    func focusedWindow(of pid: pid_t) -> ManagedWindow? {
        guard let w = world.apps.first(where: { $0.pid == pid })?.focused, w.space == world.space, !w.closed else { return nil }
        return World.Handle(w)
    }

    func watch(_ window: ManagedWindow) { World.unwrap(window)?.watched = true }
    func unwatch(_ window: ManagedWindow) { World.unwrap(window)?.watched = false }

    func topmostPID(at point: CGPoint) -> pid_t? {
        world.zOrder.first { w in
            !w.closed && !w.minimized && !w.app.hidden && w.space == world.space && w.trueFrame.contains(point)
        }?.pid
    }

    func appName(bundleID: String) -> String { world.apps.first { $0.bundleID == bundleID }?.name ?? bundleID }

    func launch(bundleID: String) {
        world.after(0.3) { [world] in
            world.launch(bundleID: bundleID, name: bundleID.components(separatedBy: ".").last ?? bundleID)
        }
    }

    func enhancedUI(_ pid: pid_t) -> Bool { world.enhanced[pid] ?? false }
    func setEnhancedUI(_ pid: pid_t, _ on: Bool) { world.enhanced[pid] = on }
}

/// Settings and saved state, kept in memory so a quit and relaunch in the
/// same scenario sees what the last run left behind.
final class SimHost: EngineHost {
    var settings = Preferences()
    var projects: [Project] = []
    var mayRun = true
    var session: Session?
    var originals: [OriginalFrame] = []
    var overviewOpen = false
    var messages: [String] = []

    func saveSession(_ session: Session) { self.session = session }
    func loadSession() -> Session? { session }
    func saveOriginals(_ frames: [OriginalFrame]) { originals = frames }
    func loadOriginals() -> [OriginalFrame] { originals }
    func clearOriginals() { originals = [] }
    func toggleOverview() {}
    func toggleCheatSheet() {}
    func engineChanged() {}
    func log(_ message: String) { messages.append(message) }
    func change(_ setting: SettingAction, context: SettingContext) { settings.apply(setting, context: context) }
}

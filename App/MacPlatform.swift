import AppKit
import ApplicationServices
import HindolaCore
import HindolaEngine

extension Engine {
    /// The app's one engine, on the real Mac.
    static let shared = Engine(platform: MacPlatform.shared, host: Store.shared)
}

/// The engine's view of the real Mac: Accessibility for windows,
/// NSWorkspace for apps, NSScreen for displays.
final class MacPlatform: Platform {
    static let shared = MacPlatform()
    private var observers: [pid_t: AppObserver] = [:]

    /// Forwards workspace and display changes to the engine.
    func start(_ engine: Engine) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)
        let ws = NSWorkspace.shared.notificationCenter
        func app(_ n: Notification) -> NSRunningApplication? { n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
        ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let a = app(n), let ref = self?.ref(a) { engine.appLaunched(ref) }
        }
        ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { n in
            if let a = app(n) { engine.appTerminated(a.processIdentifier) }
        }
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            if let a = app(n) { engine.appActivated(a.processIdentifier) }
        }
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            engine.spaceChanged()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            engine.screensChanged()
        }
        // A zoom (double-click on the title bar, the green button, Window >
        // Zoom) changes the window just after the button is up: remember where.
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            self?.lastMouseUp = MouseUp(time: CACurrentMediaTime(), location: Coordinates.toAX(CGRect(origin: NSEvent.mouseLocation, size: .zero)).origin, clickCount: event.clickCount)
        }
        engine.start()
    }

    private var mouseUpMonitor: Any?
    private(set) var lastMouseUp: MouseUp?

    private func ref(_ app: NSRunningApplication) -> AppRef {
        AppRef(pid: app.processIdentifier, bundleID: app.bundleIdentifier, name: app.localizedName ?? "",
               regular: app.activationPolicy == .regular)
    }

    // MARK: Platform

    var now: Double { CACurrentMediaTime() }

    private final class Work: Cancellable {
        let item: DispatchWorkItem
        init(_ item: DispatchWorkItem) { self.item = item }
        func cancel() { item.cancel() }
    }

    func after(_ delay: Double, _ work: @escaping () -> Void) -> Cancellable {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: item)
        return Work(item)
    }

    func currentDisplays() -> [Display] {
        Display.withNeighbours(NSScreen.screens.map { screen in
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "\(id)"
            return Display(id: id, name: screen.localizedName, uuid: uuid,
                           frame: Coordinates.toAX(screen.frame), visible: Coordinates.toAX(screen.visibleFrame))
        })
    }

    var parkY: Double { Coordinates.parkY() }
    var mouseLocation: CGPoint { Coordinates.toAX(CGRect(origin: NSEvent.mouseLocation, size: .zero)).origin }
    var mouseDown: Bool { NSEvent.pressedMouseButtons & 1 != 0 }
    var frontmostPID: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var trusted: Bool { Permissions.accessibility }
    var ownPID: pid_t { getpid() }
    var ownBundlePrefixes: [String] { [Bundle.main.bundleIdentifier ?? "com.avisekdas.hindola", "org.sparkle-project."] }

    func runningApps() -> [AppRef] { NSWorkspace.shared.runningApplications.map(ref) }

    func observe(_ pid: pid_t, _ handler: @escaping (AppEvent) -> Void) -> Bool {
        guard observers[pid] == nil else { return true }
        guard let observer = AppObserver(pid: pid, handler: { o, e in
            let w = { (el: AXUIElement) in AXWindow(element: el, pid: o.pid) }
            switch e {
            case .created(let el): handler(.created(w(el)))
            case .destroyed(let el): handler(.destroyed(w(el)))
            case .focused(let el): handler(.focused(w(el)))
            case .moved(let el): handler(.moved(w(el)))
            case .resized(let el): handler(.resized(w(el)))
            case .minimized(let el): handler(.minimized(w(el)))
            case .restored(let el): handler(.restored(w(el)))
            case .appHidden: handler(.hidden)
            case .appShown: handler(.shown)
            }
        }) else { return false }
        observers[pid] = observer
        return true
    }

    func stopObserving(_ pid: pid_t) { observers[pid] = nil }

    func windows(of pid: pid_t) -> [ManagedWindow] {
        (observers[pid]?.windows ?? []).map { AXWindow(element: $0, pid: pid) }
    }

    func focusedWindow(of pid: pid_t) -> ManagedWindow? {
        observers[pid]?.focusedWindow.map { AXWindow(element: $0, pid: pid) }
    }

    func watch(_ window: ManagedWindow) {
        guard let w = window as? AXWindow else { return }
        observers[w.pid]?.watch(window: w.element)
    }

    func unwatch(_ window: ManagedWindow) {
        guard let w = window as? AXWindow else { return }
        observers[w.pid]?.unwatch(window: w.element)
    }

    func topmostPID(at point: CGPoint) -> pid_t? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let b = info[kCGWindowBounds as String] as? [String: CGFloat],
                  CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0).contains(point)
            else { continue }
            return info[kCGWindowOwnerPID as String] as? pid_t
        }
        return nil
    }

    func appName(bundleID: String) -> String {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName ?? bundleID
    }

    func launch(bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    func isResponsive(_ pid: pid_t) -> Bool { !Unresponsive.isSkipped(pid) }
    func willRelease() { Unresponsive.clearAll() }

    func enhancedUI(_ pid: pid_t) -> Bool { AXUIElementCreateApplication(pid).bool("AXEnhancedUserInterface") == true }

    func setEnhancedUI(_ pid: pid_t, _ on: Bool) {
        guard !Unresponsive.isSkipped(pid) else { return }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString,
                                     on ? kCFBooleanTrue : kCFBooleanFalse)
    }
}

enum Coordinates {
    /// Height of the main display, the reference for flipping y.
    static var mainHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func toAX(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
    }

    static func toAppKit(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
    }

    /// Below every display: where parked windows wait.
    static func parkY() -> Double {
        let lowest = NSScreen.screens.map { toAX($0.frame).maxY }.max() ?? 2000
        return Double(lowest) - 1
    }
}

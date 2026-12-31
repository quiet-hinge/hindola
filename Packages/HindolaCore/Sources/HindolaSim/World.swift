import CoreGraphics
import Foundation
import HindolaCore
import HindolaEngine

/// Deterministic random numbers, so every failing run can be replayed.
public struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    public init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// How a pretend app behaves when Hindola moves its windows.
public struct AppQuirks: Codable, Equatable {
    /// Refuses to be narrower than this (Outlook, some IDEs).
    public var minWidth: Double = 300
    public var minHeight: Double = 200
    /// Applies a new size a little later instead of at once (some Electron apps).
    public var lagsResize: Double = 0
    /// Delay before it reports moves and resizes.
    public var notifyDelay: Double = 0.01
    /// Refuses observers for this many attempts after launch.
    public var slowStart = 0
    /// Enhanced User Interface on (Chromium, Electron).
    public var enhancedUI = false
    /// Sizes snap UP to whole steps (Terminal's rows and columns), so a
    /// request lands a little bigger than asked. 0 means any size.
    public var stepWidth: Double = 0
    /// Widths snap DOWN to whole steps instead, plus a 3 pt margin
    /// (Terminal's columns and padding).
    public var roundWidthDown = false
    public var stepHeight: Double = 0
    /// Windows that can't be resized at all (some utilities).
    public var fixedSize = false

    public init() {}

    /// The size a request for `size` ends up at: not under the minimums,
    /// then up to whole steps.
    public func landed(_ size: CGSize) -> CGSize {
        func snapped(_ v: Double, _ step: Double) -> Double { step > 0 ? (v / step).rounded(.up) * step : v }
        let width = roundWidthDown && stepWidth > 0
            ? max(minWidth, ((size.width - 3) / stepWidth).rounded(.down) * stepWidth + 3)
            : snapped(max(size.width, minWidth), stepWidth)
        return CGSize(width: width,
                      height: snapped(max(size.height, minHeight), stepHeight))
    }
}

/// A simulated Mac: displays, apps, windows, pointer and a virtual clock.
/// The engine sees it only through `SimPlatform`.
public final class World {
    // MARK: Clock

    private struct Job {
        var time: Double
        var seq: Int
        var work: () -> Void
        var token: Token
    }

    final class Token: Cancellable {
        var cancelled = false
        func cancel() { cancelled = true }
    }

    public private(set) var now: Double = 0
    private var jobs: [Job] = []
    private var seq = 0

    @discardableResult
    func after(_ delay: Double, _ work: @escaping () -> Void) -> Cancellable {
        let token = Token()
        seq += 1
        jobs.append(Job(time: now + max(0, delay), seq: seq, work: work, token: token))
        return token
    }

    /// Runs everything due up to `seconds` from now, in time order.
    public func run(for seconds: Double) {
        let end = now + seconds
        while true {
            jobs.removeAll { $0.token.cancelled }
            guard let index = jobs.indices.min(by: { (jobs[$0].time, jobs[$0].seq) < (jobs[$1].time, jobs[$1].seq) }),
                  jobs[index].time <= end else { break }
            let job = jobs.remove(at: index)
            now = max(now, job.time)
            job.work()
        }
        now = end
    }

    // MARK: Things on screen

    public final class App {
        public let pid: pid_t
        public let bundleID: String
        public let name: String
        public var quirks: AppQuirks
        public var windows: [Window] = []
        public var hidden = false
        public var focused: Window?
        var handler: ((AppEvent) -> Void)?
        var observeAttempts = 0

        init(pid: pid_t, bundleID: String, name: String, quirks: AppQuirks) {
            self.pid = pid
            self.bundleID = bundleID
            self.name = name
            self.quirks = quirks
        }
    }

    public final class Window: ManagedWindow {
        public let serial: Int
        unowned let world: World
        public unowned let app: App
        public var title: String
        /// Where the window really is.
        public var trueFrame: CGRect
        public var minimized = false
        public var fullScreen = false
        var windowedFrame: CGRect?
        /// Where a macOS zoom took the window from.
        var preZoomFrame: CGRect?
        public var closed = false
        public var space = 0
        var watched = false
        var requestedSize: CGSize?

        init(serial: Int, world: World, app: App, title: String, frame: CGRect) {
            self.serial = serial
            self.world = world
            self.app = app
            self.title = title
            self.trueFrame = frame
        }

        public var pid: pid_t { app.pid }
        public var bundleID: String? { app.bundleID }
        public var frame: CGRect? { closed ? nil : trueFrame }
        public var isTileable: Bool { !minimized && !fullScreen && !closed }
        public var isResizable: Bool { !app.quirks.fixedSize }
        public var isMinimized: Bool { minimized }
        public var isFullScreen: Bool { fullScreen }
        public var isHidden: Bool { app.hidden }
        public var exists: Bool { !closed }
        public func isSame(_ other: ManagedWindow) -> Bool { World.unwrap(other) === self }

        @discardableResult
        public func setFrame(_ r: CGRect, known: CGRect?) -> CGRect? {
            guard !closed else { return nil }
            world.frameSets += 1
            let q = app.quirks
            let size = q.landed(r.size)
            let sizeChanged = size != trueFrame.size
            var origin = r.origin
            // macOS keeps a window's title bar below the menu bar.
            if let top = world.menuBarBottom(forX: origin.x, width: size.width), origin.y < top { origin.y = top }
            // A window put entirely off the side of the screens is pulled back
            // so 40 pt show (measured in the VM: a Terminal asked to end 18 pt
            // left of the screen ended 40 pt into it).
            origin.x = world.keptOnScreen(x: origin.x, y: origin.y, size: size)
            let moved = origin != trueFrame.origin
            trueFrame.origin = origin
            if sizeChanged {
                if q.lagsResize > 0 {
                    // Each request lands a moment later, the latest one last.
                    requestedSize = size
                    world.after(q.lagsResize) { [weak self] in
                        guard let self, !self.closed, let size = self.requestedSize, size != self.trueFrame.size else { return }
                        self.trueFrame.size = size
                        self.world.notify(self, .resized(self))
                    }
                } else {
                    trueFrame.size = size
                }
            }
            if moved { world.notify(self, .moved(self)) }
            if sizeChanged, q.lagsResize == 0 { world.notify(self, .resized(self)) }
            // Report the real frame whenever the window isn't the size asked for.
            return (sizeChanged || size != r.size) ? trueFrame : nil
        }

        public func focus() {
            world.activate(self)
        }
    }

    public private(set) var displays: [Display] = []
    public private(set) var apps: [App] = []
    public var frontmost: App?
    /// Front-to-back stacking of windows.
    public private(set) var zOrder: [Window] = []
    public var mouse = CGPoint(x: 100, y: 100)
    public var mouseDown = false
    public var lastMouseUp: MouseUp?
    public var space = 0
    /// The Space the system's window lists describe; it catches up with
    /// `space` a moment after a switch, as on a real Mac.
    public private(set) var listedSpace = 0
    private var spaceBeforeFullScreen: [Int: Int] = [:]
    private var nextFullScreenSpace = 100
    public private(set) var frameSets = 0
    public private(set) var enhancedToggles = 0
    var enhanced: [pid_t: Bool] = [:]
    private var nextPID: pid_t = 1000
    private var nextSerial = 1
    /// Called when the engine should hear about launches and activations
    /// (NSWorkspace notifications in the real app).
    var onLaunch: ((App) -> Void)?
    var onTerminate: ((pid_t) -> Void)?
    var onActivate: ((pid_t) -> Void)?
    var onScreens: (() -> Void)?
    var onSpace: (() -> Void)?
    /// macOS itself moved a window (a display went away).
    var onSystemMove: ((Window) -> Void)?

    public init(displays: [Display]) {
        self.displays = Display.withNeighbours(displays)
    }

    public var parkY: Double { Double(displays.map(\.frame.maxY).max() ?? 2000) - 1 }

    func keptOnScreen(x: CGFloat, y: CGFloat, size: CGSize) -> CGFloat {
        let level = displays.filter { y < $0.frame.maxY - 1 && y + size.height > $0.frame.minY }
        guard !level.isEmpty, !level.contains(where: { x < $0.frame.maxX && x + size.width > $0.frame.minX }) else { return x }
        let left = level.map(\.frame.minX).min()!, right = level.map(\.frame.maxX).max()!
        if x + size.width <= left { return left - size.width + 40 }
        if x >= right { return right - 40 }
        return x
    }

    func menuBarBottom(forX x: CGFloat, width: CGFloat) -> CGFloat? {
        guard let main = displays.first else { return nil }
        let overlaps = x < main.frame.maxX && x + width > main.frame.minX
        return overlaps ? main.visible.minY - 1 : nil
    }

    func notify(_ window: Window, _ event: AppEvent) {
        let app = window.app
        let windowLevel: Bool
        switch event {
        case .moved, .resized, .destroyed, .minimized, .restored: windowLevel = true
        default: windowLevel = false
        }
        if windowLevel, !window.watched { return }
        after(app.quirks.notifyDelay) { app.handler?(event) }
    }

    // MARK: User and system actions

    @discardableResult
    public func launch(bundleID: String, name: String, quirks: AppQuirks = AppQuirks(), windows: Int = 1) -> App {
        nextPID += 1
        let app = App(pid: nextPID, bundleID: bundleID, name: name, quirks: quirks)
        apps.append(app)
        enhanced[app.pid] = quirks.enhancedUI
        onLaunch?(app)
        for _ in 0..<windows { openWindow(in: app) }
        return app
    }

    public func quit(_ app: App) {
        for w in app.windows { w.closed = true }
        zOrder.removeAll { $0.app === app }
        apps.removeAll { $0 === app }
        if frontmost === app { frontmost = nil }
        onTerminate?(app.pid)
    }

    @discardableResult
    public func openWindow(in app: App, frame: CGRect? = nil, title: String? = nil) -> Window {
        // A new window never opens inside another app's full-screen Space:
        // macOS goes back to the desktop first.
        if space >= 100, !(apps.flatMap(\.windows).contains { $0.space == space && $0.fullScreen && $0.app === app }) {
            switchSpace(to: 0)
        }
        let d = displays.first!.visible
        let f = frame ?? CGRect(x: d.minX + 60 + CGFloat(nextSerial % 7) * 40, y: d.minY + 40 + CGFloat(nextSerial % 5) * 30,
                                width: min(d.width * 0.6, 900), height: min(d.height * 0.7, 700))
        let w = Window(serial: nextSerial, world: self, app: app, title: title ?? "\(app.name) \(nextSerial)", frame: f)
        w.trueFrame.size = app.quirks.landed(w.trueFrame.size)
        w.space = space
        nextSerial += 1
        app.windows.append(w)
        zOrder.insert(w, at: 0)
        after(0.005) { app.handler?(.created(w)) }
        activate(w)
        return w
    }

    public func close(_ w: Window) {
        guard !w.closed else { return }
        w.closed = true
        w.app.windows.removeAll { $0 === w }
        zOrder.removeAll { $0 === w }
        notify(w, .destroyed(w))
        if w.app.focused === w {
            w.app.focused = w.app.windows.last
            if let next = w.app.focused { notify(next, .focused(next)) }
        }
    }

    public func activate(_ w: Window) {
        guard !w.closed else { return }
        let app = w.app
        zOrder.removeAll { $0 === w }
        zOrder.insert(w, at: 0)
        let changedWindow = app.focused !== w
        app.focused = w
        if app.hidden {
            app.hidden = false
            after(app.quirks.notifyDelay) { app.handler?(.shown) }
        }
        if frontmost !== app {
            frontmost = app
            after(0.02) { [weak self] in self?.onActivate?(app.pid) }
        } else if changedWindow {
            notify(w, .focused(w))
        }
    }

    public func minimize(_ w: Window) {
        guard !w.closed, !w.minimized else { return }
        w.minimized = true
        notify(w, .minimized(w))
    }

    public func restore(_ w: Window) {
        guard !w.closed, w.minimized else { return }
        w.minimized = false
        notify(w, .restored(w))
        activate(w)
    }

    public func hide(_ app: App) {
        app.hidden = true
        if frontmost === app { frontmost = nil }
        after(app.quirks.notifyDelay) { app.handler?(.hidden) }
    }

    public func unhide(_ app: App) {
        app.hidden = false
        after(app.quirks.notifyDelay) { app.handler?(.shown) }
        if let w = app.windows.last { activate(w) }
    }

    public func toggleFullScreen(_ w: Window) {
        guard !w.closed else { return }
        w.fullScreen.toggle()
        // Full screen is a Space of its own: going in and out switches Space.
        if w.fullScreen {
            spaceBeforeFullScreen[w.serial] = space
            nextFullScreenSpace += 1
            w.space = nextFullScreenSpace
            switchSpace(to: nextFullScreenSpace)
        } else {
            let back = spaceBeforeFullScreen.removeValue(forKey: w.serial) ?? 0
            w.space = back
            switchSpace(to: back)
        }
        // Leaving full screen puts the window back where it was.
        if w.fullScreen { w.windowedFrame = w.trueFrame }
        if w.fullScreen, let d = displays.first(where: { $0.frame.intersects(w.trueFrame) }) ?? displays.first {
            w.trueFrame = d.frame
        } else {
            w.trueFrame = w.windowedFrame ?? CGRect(x: 200, y: 200, width: max(800, w.app.quirks.minWidth), height: 600)
        }
        // The old frame may predate a display change: keep the title bar below the menu bar.
        if let top = menuBarBottom(forX: w.trueFrame.minX, width: w.trueFrame.width), w.trueFrame.minY < top {
            w.trueFrame.origin.y = top
        }
        onSystemMove?(w)
        notify(w, .resized(w))
    }

    /// The user drags a window by its title bar and lets go.
    public func drag(_ w: Window, by delta: CGPoint, steps: Int = 10) {
        guard !w.closed else { return }
        mouseDown = true
        for i in 1...steps {
            after(Double(i) * 0.03) { [weak self, weak w] in
                guard let self, let w, !w.closed else { return }
                w.trueFrame.origin.x += delta.x / CGFloat(steps)
                w.trueFrame.origin.y += delta.y / CGFloat(steps)
                // macOS won't let a title bar go above the menu bar.
                if let top = self.menuBarBottom(forX: w.trueFrame.minX, width: w.trueFrame.width), w.trueFrame.minY < top {
                    w.trueFrame.origin.y = top
                }
                self.mouse = CGPoint(x: w.trueFrame.midX, y: w.trueFrame.minY + 10)
                self.notify(w, .moved(w))
            }
        }
        after(Double(steps) * 0.03 + 0.05) { [weak self] in self?.mouseDown = false; self?.lastMouseUp = MouseUp(time: self?.now ?? 0, location: self?.mouse ?? .zero) }
    }

    /// The user drags a window's right edge.
    public func resize(_ w: Window, toWidth width: Double) {
        guard !w.closed else { return }
        mouseDown = true
        after(0.1) { [weak self, weak w] in
            guard let self, let w, !w.closed else { return }
            w.trueFrame.size.width = w.app.quirks.landed(CGSize(width: width, height: w.trueFrame.height)).width
            self.notify(w, .resized(w))
        }
        after(0.25) { [weak self] in self?.mouseDown = false; self?.lastMouseUp = MouseUp(time: self?.now ?? 0, location: self?.mouse ?? .zero) }
    }

    /// The app renames a window. Accessibility tells nobody; the engine
    /// reads titles when it looks.
    public func retitle(_ w: Window, to title: String) {
        w.title = title
    }

    /// macOS tiles a window into `frame`, as far as the app allows. By
    /// mouse the user drags it a little towards the screen edge first and
    /// macOS tiles it once the button is let go; by keyboard or the Window
    /// menu there is no drag.
    public func tile(_ w: Window, to frame: CGRect, byMouse: Bool = true) {
        guard !w.closed else { return }
        if byMouse {
            mouseDown = true
            after(0.05) { [weak self, weak w] in
                guard let self, let w, !w.closed else { return }
                w.trueFrame.origin.x += 30
                self.notify(w, .moved(w))
            }
            after(0.15) { [weak self] in self?.mouseDown = false; self?.lastMouseUp = MouseUp(time: self?.now ?? 0, location: self?.mouse ?? .zero) }
        }
        after(0.2) { [weak self, weak w] in
            guard let self, let w, !w.closed else { return }
            w.trueFrame = CGRect(origin: frame.origin, size: w.app.quirks.landed(frame.size))
            if byMouse { self.mouse = CGPoint(x: w.trueFrame.midX, y: w.trueFrame.minY + 10) }
            self.notify(w, .moved(w))
            self.notify(w, .resized(w))
        }
    }

    /// The user zooms a window (double-click on the title bar, the green
    /// button, or Window > Zoom): a click, then the app moves the window
    /// to `frame` a moment after the button is up.
    public func zoom(_ w: Window, to frame: CGRect, fromMenu: Bool = false, doubleClick: Bool = false) {
        guard !w.closed else { return }
        if fromMenu, let top = menuBarBottom(forX: w.trueFrame.midX, width: 0) {
            mouse = CGPoint(x: w.trueFrame.midX, y: top - 10)
        } else {
            mouse = CGPoint(x: w.trueFrame.minX + min(w.trueFrame.width / 2, 150), y: w.trueFrame.minY + 10)
        }
        lastMouseUp = MouseUp(time: now, location: mouse, clickCount: doubleClick ? 2 : 1)
        after(0.2) { [weak self, weak w] in
            guard let self, let w, !w.closed else { return }
            w.trueFrame = CGRect(origin: frame.origin, size: w.app.quirks.landed(frame.size))
            self.notify(w, .moved(w))
            self.notify(w, .resized(w))
        }
    }

    /// A real macOS zoom: the window goes to the app's standard frame `std`
    /// (the whole visible area for most apps), or, when it already sits
    /// there, back to where it was before the last zoom.
    public func macOSZoom(_ w: Window, std: CGRect, fromMenu: Bool = false, doubleClick: Bool = false) {
        guard !w.closed else { return }
        let landed = CGRect(origin: std.origin, size: w.app.quirks.landed(std.size))
        let atStd = abs(w.trueFrame.minX - landed.minX) < 3 && abs(w.trueFrame.minY - landed.minY) < 3
            && abs(w.trueFrame.width - landed.width) < 3 && abs(w.trueFrame.height - landed.height) < 3
        let target: CGRect
        if atStd, let back = w.preZoomFrame { target = back } else { w.preZoomFrame = w.trueFrame; target = landed }
        zoom(w, to: target, fromMenu: fromMenu, doubleClick: doubleClick)
    }

    public func setDisplays(_ list: [Display]) {
        let removed = displays.filter { d in !list.contains { $0.id == d.id } }
        displays = Display.withNeighbours(list)
        // macOS moves windows off a display that went away.
        if let main = displays.first {
            for w in apps.flatMap(\.windows) where removed.contains(where: { $0.frame.contains(CGPoint(x: w.trueFrame.midX, y: w.trueFrame.minY + 20)) }) {
                w.trueFrame.origin = CGPoint(x: main.visible.minX + 40, y: main.visible.minY + 40)
                onSystemMove?(w)
                notify(w, .moved(w))
            }
        }
        after(0.05) { [weak self] in self?.onScreens?() }
    }

    public func switchSpace(to space: Int) {
        self.space = space
        after(0.05) { [weak self] in self?.onSpace?() }
        after(0.25) { [weak self] in self?.listedSpace = space }
    }

    public var allWindows: [Window] { apps.flatMap(\.windows) }

    /// The window behind a handle the engine holds.
    public static func unwrap(_ w: ManagedWindow) -> Window? {
        (w as? Handle)?.window ?? (w as? Window)
    }

    /// Like an Accessibility element: a new object every time the platform
    /// hands a window out, so the engine must compare with `isSame`.
    final class Handle: ManagedWindow {
        let window: Window
        init(_ window: Window) { self.window = window }
        var pid: pid_t { window.pid }
        var bundleID: String? { window.bundleID }
        var title: String { window.title }
        var frame: CGRect? { window.frame }
        var isTileable: Bool { window.isTileable }
        var isResizable: Bool { window.isResizable }
        var isMinimized: Bool { window.isMinimized }
        var isFullScreen: Bool { window.isFullScreen }
        var isHidden: Bool { window.isHidden }
        var exists: Bool { window.exists }
        func setFrame(_ r: CGRect, known: CGRect?) -> CGRect? { window.setFrame(r, known: known) }
        func focus() { window.focus() }
        func isSame(_ other: ManagedWindow) -> Bool { World.unwrap(other) === window }
    }
}

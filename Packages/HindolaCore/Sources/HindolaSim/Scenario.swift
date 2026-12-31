import CoreGraphics
import Foundation
import HindolaCore
import HindolaEngine

/// One thing a user or macOS does. Indexes pick among what exists at that
/// moment (taken modulo the count), so any step list replays exactly.
public enum Step: Codable, Equatable {
    case launch(kind: Int)
    case openWindow(app: Int)
    case close(window: Int)
    case click(window: Int)
    case minimize(window: Int)
    case restoreMinimized(window: Int)
    case hide(app: Int)
    case unhide(app: Int)
    case fullScreen(window: Int)
    case quit(app: Int)
    case key(String)
    case swipe(dx: Double, flick: Bool, vertical: Bool, onTitleBar: Bool)
    case wheel(delta: Double)
    case drag(window: Int, dx: Double, dy: Double)
    case resize(window: Int, width: Double)
    case displays(config: Int)
    case space(Int)
    case pause
    case resume
    case relaunch
    case toggleLoop
    case toggleAnimate
    /// Turns the app's "float" rule on or off from the menu bar.
    case floatApp(app: Int)
    /// Turns the app's "stack new windows" rule on or off.
    case stackApp(app: Int)
    /// The app renames a window to a title a default rule floats (a
    /// meeting, picture in picture), or back.
    case retitle(window: Int)
    /// macOS tiles a window: the user drags it to a screen edge, or uses
    /// the keyboard or Window menu.
    case tile(window: Int, shape: Int, byMouse: Bool)
    /// The user zooms a window (title bar double-click, green button or
    /// Window > Zoom) and the app picks `width` of the screen, or all of it.
    case zoom(window: Int, width: Double, menu: Bool)
}

public struct Scenario: Codable {
    public var seed: UInt64
    public var displayConfig: Int
    public var animate: Bool
    public var loop: Bool
    public var centering: Centering
    public var startApps: [Int]
    public var steps: [Step]
}

public struct Violation: Codable, Equatable {
    public var kind: String
    public var step: Int
    public var detail: String
}

/// Pretend apps, modelled on real ones' behaviour.
enum Catalog {
    static let apps: [(id: String, name: String, quirks: AppQuirks)] = {
        var outlook = AppQuirks(); outlook.minWidth = 1100; outlook.minHeight = 500
        var chrome = AppQuirks(); chrome.enhancedUI = true; chrome.lagsResize = 0.03; chrome.minWidth = 500
        var slack = AppQuirks(); slack.enhancedUI = true; slack.lagsResize = 0.06; slack.slowStart = 2; slack.minWidth = 600
        var calculator = AppQuirks(); calculator.fixedSize = true; calculator.minWidth = 230
        var finder = AppQuirks(); finder.minWidth = 400
        var textEdit = AppQuirks(); textEdit.minWidth = 300; textEdit.notifyDelay = 0.04
        var teams = AppQuirks(); teams.enhancedUI = true; teams.lagsResize = 0.1; teams.minWidth = 720; teams.slowStart = 3
        // Measured in the VM: Terminal asked 500x660 returned 499x664 (whole
        // columns and rows); Notes won't go under ~680 tall; Safari 575 wide;
        // Calendar 681 wide.
        var terminal = AppQuirks(); terminal.stepWidth = 7; terminal.roundWidthDown = true; terminal.stepHeight = 17; terminal.minWidth = 200
        var notes = AppQuirks(); notes.minWidth = 400; notes.minHeight = 680
        var safari = AppQuirks(); safari.minWidth = 575
        var calendar = AppQuirks(); calendar.minWidth = 681
        return [
            ("com.apple.Safari", "Safari", safari),
            ("com.microsoft.Outlook", "Outlook", outlook),
            ("com.google.Chrome", "Chrome", chrome),
            ("com.tinyspeck.slackmacgap", "Slack", slack),
            ("com.apple.finder", "Finder", finder),
            ("com.apple.TextEdit", "TextEdit", textEdit),
            ("com.apple.calculator", "Calculator", calculator),
            ("com.microsoft.teams2", "Teams", teams),
            ("com.apple.Terminal", "Terminal", terminal),
            ("com.apple.Notes", "Notes", notes),
            ("com.apple.iCal", "Calendar", calendar),
        ]
    }()

    static func display(_ id: CGDirectDisplayID, _ name: String, x: CGFloat, width: CGFloat, height: CGFloat, menuBar: CGFloat = 38, dock: CGFloat = 0) -> Display {
        Display(id: id, name: name, uuid: "uuid-\(id)", frame: CGRect(x: x, y: 0, width: width, height: height),
                visible: CGRect(x: x, y: menuBar, width: width, height: height - menuBar - dock))
    }

    /// 0 laptop, 1 laptop + external to the right, 2 external only,
    /// 3 ultrawide, 4 laptop + external to the left.
    static func displays(_ config: Int) -> [Display] {
        let laptop = display(1, "Built-in Retina Display", x: 0, width: 1512, height: 982)
        let external = display(2, "Studio Display", x: 1512, width: 2560, height: 1440, menuBar: 25)
        switch config % 5 {
        case 0: return [laptop]
        case 1: return [laptop, external]
        case 2: return [display(2, "Studio Display", x: 0, width: 2560, height: 1440, menuBar: 25, dock: 70)]
        case 3: return [display(3, "Ultrawide", x: 0, width: 3440, height: 1440, menuBar: 25)]
        default: return [laptop, display(2, "Studio Display", x: -2560, width: 2560, height: 1440, menuBar: 25)]
        }
    }
}

/// Plays a scenario against a fresh engine in a fresh simulated Mac and
/// checks, after every step, the rules Hindola must never break.
public final class Runner {
    public let scenario: Scenario
    let world: World
    let platform: SimPlatform
    let host = SimHost()
    var engine: Engine
    var gestures = GestureRecognizer()
    /// Where each window should return to on quit or pause.
    var expected: [Int: CGRect] = [:]
    public private(set) var violations: [Violation] = []
    public private(set) var stepsRun = 0
    /// Called after every step with a description of the screen.
    public var trace: ((String) -> Void)?

    public func describe() -> String {
        let snap = engine.snapshot()
        var lines: [String] = []
        lines.append("  front: \(world.frontmost?.focused?.title ?? "-")  space \(world.space)  paused \(engine.paused)")
        for d in snap.displays {
            lines.append("  display \(d.name) visible x \(Int(d.visible.minX))-\(Int(d.visible.maxX))")
            guard let strip = snap.strips[d.id] else { continue }
            lines.append("    strip focus \(strip.focus) offset \(Int(strip.offset))")
            for (c, col) in strip.columns.enumerated() {
                let names = col.windows.map { id -> String in
                    guard let w = snap.tracked[id].flatMap(World.unwrap) else { return "?" }
                    let f = w.trueFrame
                    return "\(w.title)[\(Int(f.minX))..\(Int(f.maxX)) y\(Int(f.minY)) \(w.minimized ? "min" : "")\(w.app.hidden ? "hid" : "")\(w.space != world.space ? "otherSpace" : "")]"
                }
                lines.append("    col \(c) w\(String(format: "%.2f", col.width))\(col.linked ? " linked" : ""): " + names.joined(separator: ", "))
            }
        }
        let untracked = world.allWindows.filter { w in !snap.tracked.values.contains { World.unwrap($0) === w } }
        if !untracked.isEmpty { lines.append("  untracked: " + untracked.map { "\($0.title)\($0.minimized ? "(min)" : "")\($0.fullScreen ? "(fs)" : "")" }.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    public init(_ scenario: Scenario) {
        self.scenario = scenario
        world = World(displays: Catalog.displays(scenario.displayConfig))
        platform = SimPlatform(world: world)
        host.settings.animate = scenario.animate
        host.settings.layout.loop = scenario.loop
        host.settings.layout.centering = scenario.centering
        engine = Engine(platform: platform, host: host)
        wire()
    }

    private func wire() {
        world.onLaunch = { [weak self] app in
            // Note the windows' frames before Hindola gets to move them.
            guard let self else { return }
            for w in self.world.allWindows where self.expected[w.serial] == nil { self.expected[w.serial] = w.trueFrame }
            self.engine.appLaunched(AppRef(pid: app.pid, bundleID: app.bundleID, name: app.name, regular: true))
        }
        world.onTerminate = { [weak self] pid in self?.engine.appTerminated(pid) }
        world.onActivate = { [weak self] pid in self?.engine.appActivated(pid) }
        world.onScreens = { [weak self] in self?.engine.screensChanged() }
        world.onSpace = { [weak self] in self?.engine.spaceChanged() }
        // A window Hindola isn't managing that macOS moves has a new "before".
        world.onSystemMove = { [weak self] w in
            guard let self, !self.engine.snapshot().tracked.values.contains(where: { World.unwrap($0) === w }) else { return }
            self.expected[w.serial] = w.trueFrame
        }
    }

    /// Runs every step, stopping at the first broken rule when `stopEarly`.
    public func run(stopEarly: Bool = true) {
        for kind in scenario.startApps { launch(kind) }
        world.run(for: 0.5)
        recordExpected()
        engine.debug = trace != nil
        engine.start()
        settle()
        check(step: -1)
        trace?("start\n" + host.messages.map { "    · " + $0 }.joined(separator: "\n") + "\n" + describe())
        host.messages.removeAll()
        for (i, step) in scenario.steps.enumerated() {
            perform(step, index: i)
            settle()
            trace?("step \(i): \(step)\n" + host.messages.map { "    · " + $0 }.joined(separator: "\n") + "\n" + describe())
            host.messages.removeAll()
            check(step: i)
            // What the engine did while the screen was supposed to be idle.
            if let trace, !host.messages.isEmpty {
                trace("  while idle:\n" + host.messages.map { "    · " + $0 }.joined(separator: "\n"))
                host.messages.removeAll()
            }
            stepsRun = i + 1
            if stopEarly, !violations.isEmpty { return }
        }
        // Quitting must put everything back.
        engine.releaseWindows()
        world.run(for: 0.3)
        checkRestored(step: scenario.steps.count)
    }

    private func launch(_ kind: Int) {
        let entry = Catalog.apps[kind % Catalog.apps.count]
        // A second copy of a running app opens another window instead.
        if let app = world.apps.first(where: { $0.bundleID == entry.id }) {
            let w = world.openWindow(in: app)
            expected[w.serial] = w.trueFrame
        } else {
            world.launch(bundleID: entry.id, name: entry.name, quirks: entry.quirks)
        }
    }

    private func recordExpected() {
        // A full-screen window's frame isn't a "before"; it keeps its last windowed one.
        for w in world.allWindows where !w.fullScreen { expected[w.serial] = w.trueFrame }
    }

    private func settle() {
        world.run(for: 2.0)
    }

    private func pick(_ i: Int) -> World.Window? {
        let all = world.allWindows.filter { $0.space == world.space }
        return all.isEmpty ? nil : all[abs(i) % all.count]
    }

    /// A window the user can actually grab: at least partly on screen.
    private func pickVisible(_ i: Int) -> World.Window? {
        let all = world.allWindows.filter { w in
            w.space == world.space && !w.minimized && !w.app.hidden &&
                world.displays.contains { $0.visible.intersection(w.trueFrame).width > 60 }
        }
        return all.isEmpty ? nil : all[abs(i) % all.count]
    }

    private func pickApp(_ i: Int) -> World.App? {
        world.apps.isEmpty ? nil : world.apps[abs(i) % world.apps.count]
    }

    private func perform(_ step: Step, index: Int) {
        switch step {
        case .launch(let kind):
            launch(kind)
            world.run(for: 0.01)
            for w in world.allWindows where expected[w.serial] == nil { expected[w.serial] = w.trueFrame }
        case .openWindow(let a):
            if let app = pickApp(a) {
                let w = world.openWindow(in: app)
                expected[w.serial] = w.trueFrame
            }
        case .close(let i): if let w = pick(i) { world.close(w) }
        case .click(let i): if let w = pickVisible(i) { world.activate(w) }
        case .minimize(let i): if let w = pick(i) { world.minimize(w) }
        case .restoreMinimized(let i):
            if let w = world.allWindows.filter({ $0.minimized }).first ?? pick(i) { world.restore(w) }
        case .hide(let a): if let app = pickApp(a) { world.hide(app) }
        case .unhide(let a): if let app = world.apps.first(where: { $0.hidden }) ?? pickApp(a) { world.unhide(app) }
        case .fullScreen(let i): if let w = pick(i) { world.toggleFullScreen(w) }
        case .quit(let a): if let app = pickApp(a) { world.quit(app) }
        case .key(let id): if let action = Action(id: id) { engine.perform(action) }
        case .swipe(let dx, let flick, let vertical, let onTitleBar):
            swipe(dx: dx, flick: flick, vertical: vertical, onTitleBar: onTitleBar)
        case .wheel(let delta):
            for i in 0..<4 {
                world.after(Double(i) * 0.05) { [weak self] in
                    guard let self else { return }
                    _ = self.gestures.handle(ScrollInput(phase: 0, dx: 0, dy: delta, point: self.world.mouse, held: true), self.engine)
                }
            }
        case .drag(let i, let dx, let dy):
            // Grabbing a window brings it to the front, as on a real Mac.
            if let w = pickVisible(i) { world.activate(w); world.drag(w, by: CGPoint(x: dx, y: dy)) }
        case .resize(let i, let width):
            if let w = pickVisible(i) { world.activate(w); world.resize(w, toWidth: width) }
        case .displays(let config): world.setDisplays(Catalog.displays(config))
        case .space(let n): world.switchSpace(to: n % 2)
        case .pause:
            guard !engine.paused else { break }
            engine.setPaused(true)
            world.run(for: 0.3)
            checkRestored(step: index)
        case .resume:
            guard engine.paused else { break }
            recordExpected()
            engine.setPaused(false)
        case .relaunch:
            engine.saveSession()
            engine.releaseWindows()
            world.run(for: 0.3)
            checkRestored(step: index)
            recordExpected()
            gestures = GestureRecognizer()
            engine = Engine(platform: platform, host: host)
            engine.debug = trace != nil
            engine.start()
        case .toggleLoop:
            host.settings.layout.loop.toggle()
            engine.settingsChanged()
        case .toggleAnimate:
            host.settings.animate.toggle()
            engine.settingsChanged()
        case .stackApp(let a):
            guard let app = pickApp(a) else { break }
            if let i = host.settings.rules.firstIndex(where: { $0.bundleID == app.bundleID }) {
                host.settings.rules[i].stack.toggle()
            } else {
                host.settings.rules.append(AppRule(bundleID: app.bundleID, name: app.name, stack: true))
            }
            engine.settingsChanged()
        case .retitle(let i): if let w = pick(i) { retitle(w) }
        case .tile(let i, let shape, let byMouse):
            guard let w = pickVisible(i),
                  let d = world.displays.first(where: { $0.frame.contains(CGPoint(x: w.trueFrame.midX, y: w.trueFrame.minY + 20)) }) ?? world.displays.first else { break }
            let shapes = Layout.tileShapes(in: d.visible)
            world.activate(w)
            world.tile(w, to: shapes[abs(shape) % shapes.count], byMouse: byMouse)
        case .zoom(let i, let width, let menu):
            guard let w = pickVisible(i),
                  let d = world.displays.first(where: { $0.frame.contains(CGPoint(x: w.trueFrame.midX, y: w.trueFrame.minY + 20)) }) ?? world.displays.first else { break }
            let v = d.visible
            world.activate(w)
            world.zoom(w, to: CGRect(x: width >= 1 ? v.minX : v.minX + 10, y: v.minY, width: v.width * min(width, 1), height: v.height), fromMenu: menu)
        case .floatApp(let a):
            guard let app = pickApp(a) else { break }
            if let i = host.settings.rules.firstIndex(where: { $0.bundleID == app.bundleID }) {
                host.settings.rules[i].float.toggle()
            } else {
                host.settings.rules.append(AppRule(bundleID: app.bundleID, name: app.name, float: true))
            }
            let floats = host.settings.rule(for: app.bundleID)?.float == true
            let snap = engine.snapshot()
            let managed = snap.tracked.filter { !snap.floating.contains($0.key) }.values.compactMap(World.unwrap)
            // Windows joining the strip are put back where they are now.
            if !floats { for w in world.allWindows where w.app === app { expected[w.serial] = w.trueFrame } }
            engine.settingsChanged()
            world.run(for: 0.3)
            // Windows let go return to where they were before Hindola.
            if floats, !engine.paused {
                for w in managed where w.app === app && !w.closed && !w.minimized && !w.fullScreen && !w.app.hidden && w.space == world.space {
                    guard let want = expected[w.serial], world.displays.contains(where: { $0.visible.intersection(want).width > want.width * 0.8 }) else { continue }
                    let f = w.trueFrame
                    if abs(f.minX - want.minX) > 1 || abs(f.minY - want.minY) > 1 || abs(f.width - want.width) > 1 {
                        report("not-restored", index, "floated \(w.title) at \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width)) wide; was \(Int(want.minX)),\(Int(want.minY)) \(Int(want.width)) wide")
                    }
                }
            }
        }
    }

    /// Titles that the default rules float, for apps in the catalog.
    private static let floatTitles = ["Meeting", "Picture in picture"]

    /// Renames a window to a floating title or back. The engine's sweep
    /// notices titles; it runs at once here so every step sees the result.
    private func retitle(_ w: World.Window) {
        let plain = "\(w.app.name) \(w.serial)"
        let floated = w.title != plain
        world.retitle(w, to: floated ? plain : "\(plain) \(Self.floatTitles[w.serial % Self.floatTitles.count])")
        // A window coming back into the strip is put back where it is now.
        if floated, !engine.snapshot().tracked.values.contains(where: { World.unwrap($0) === w }) {
            expected[w.serial] = w.trueFrame
        }
        engine.sweep()
    }

    /// A two-finger swipe: phases every 8 ms, then macOS momentum for a flick.
    private func swipe(dx: Double, flick: Bool, vertical: Bool, onTitleBar: Bool) {
        guard let w = world.frontmost?.focused ?? world.zOrder.first(where: { !$0.closed && !$0.minimized }) else { return }
        let point = CGPoint(x: w.trueFrame.midX, y: w.trueFrame.minY + (onTitleBar ? 12 : 200))
        world.mouse = point
        let steps = flick ? 8 : 24
        let per = dx / Double(steps)
        var events: [ScrollInput] = [ScrollInput(phase: 128, dx: 0, dy: 0, point: point),
                                     ScrollInput(phase: 1, dx: 0, dy: 0, point: point)]
        for _ in 0..<steps {
            events.append(ScrollInput(phase: 2, dx: vertical ? per * 0.1 : per, dy: vertical ? per : per * 0.05, point: point))
        }
        events.append(ScrollInput(phase: 4, dx: 0, dy: 0, point: point))
        if flick {
            for m in [Int64(1), 2, 2, 2, 2, 3] { events.append(ScrollInput(phase: 0, momentum: m, dx: per * 0.5, dy: 0, point: point)) }
        }
        for (i, e) in events.enumerated() {
            world.after(Double(i) * 0.008) { [weak self] in
                guard let self else { return }
                _ = self.gestures.handle(e, self.engine)
            }
        }
    }

    // MARK: Rules

    private func report(_ kind: String, _ step: Int, _ detail: String) {
        violations.append(Violation(kind: kind, step: step, detail: detail))
    }

    private func eligible(_ w: World.Window, _ snap: Engine.Snapshot, ids: [ObjectIdentifier: WindowID]) -> Bool {
        guard !w.closed, !w.minimized, !w.fullScreen, !w.app.hidden, w.space == world.space,
              !w.app.quirks.fixedSize, !host.settings.floats(bundleID: w.app.bundleID, title: w.title), !engine.paused else { return false }
        if let id = ids[ObjectIdentifier(w)], snap.floating.contains(id) { return false }
        return true
    }

    private func check(step: Int) {
        let snap = engine.snapshot()
        var ids: [ObjectIdentifier: WindowID] = [:]
        for (id, ref) in snap.tracked { if let w = World.unwrap(ref) { ids[ObjectIdentifier(w)] = id } }
        var placed: [WindowID: Int] = [:]
        for strip in snap.strips.values {
            for id in strip.windowIDs { placed[id, default: 0] += 1 }
            if strip.columns.last?.linked == true { report("link", step, "last column is linked") }
        }
        for (id, n) in placed where n > 1 { report("duplicate", step, "window \(id) placed \(n) times") }

        let candidates = world.allWindows.filter { eligible($0, snap, ids: ids) }
        for w in candidates {
            guard let id = ids[ObjectIdentifier(w)], placed[id] != nil else {
                report("lost", step, "\(w.title) is not in any strip")
                continue
            }
        }
        // Visible windows must not overlap each other. Edge slivers (windows
        // parked off screen, showing no more than the peek) are left out: they
        // stack at the edge on purpose. (A sliver over a partly scrolled-off
        // window is a known quirk: see the 2026-10-25 log.)
        let sliver = max(12, host.settings.layout.effectivePeek + 1)
        for d in snap.displays {
            let shown = candidates.filter { w in
                let v = w.trueFrame.intersection(d.visible)
                return v.width > sliver && v.height > 12
            }
            for (a, x) in shown.enumerated() {
                for y in shown[(a + 1)...] {
                    let both = x.trueFrame.intersection(y.trueFrame).intersection(d.visible)
                    if both.width > 2, both.height > 2 {
                        report("overlap", step, "\(x.title) and \(y.title) overlap by \(Int(both.width))x\(Int(both.height)) on \(d.name)")
                    }
                }
            }
        }
        // The window you're working in must be on screen.
        if let w = world.frontmost?.focused, candidates.contains(where: { $0 === w }),
           let d = snap.displays.first(where: { $0.frame.contains(CGPoint(x: w.trueFrame.midX, y: w.trueFrame.minY + 20)) }) ?? snap.displays.first(where: { $0.frame.intersects(w.trueFrame) }) {
            let fits = w.trueFrame.width <= d.visible.width + 1
            if fits, w.trueFrame.minX < d.visible.minX - 1 || w.trueFrame.maxX > d.visible.maxX + 1 {
                report("focus-offscreen", step, "focused \(w.title) at x \(Int(w.trueFrame.minX))-\(Int(w.trueFrame.maxX)) on \(d.name)")
            }
        }
        if gestures.state != .idle || snap.dragging {
            report("stuck-gesture", step, "gesture state \(gestures.state), dragging \(snap.dragging)")
        }
        // Once settled, nothing should keep moving.
        let before = world.frameSets
        world.run(for: 1.5)
        // A slow app can still be settling (one or two late moves); a loop
        // keeps moving windows.
        if world.frameSets - before > 2 || engine.snapshot().moving {
            report("restless", step, "\(world.frameSets - before) window moves while idle")
        }
    }

    private func checkRestored(step: Int) {
        let snap = engine.snapshot()
        for (_, ref) in snap.tracked {
            guard let w = World.unwrap(ref), !w.closed, !w.fullScreen, var want = expected[w.serial] else { continue }
            // A display change since then can put the old spot under the menu bar; macOS clamps it.
            if let top = world.menuBarBottom(forX: want.minX, width: want.width), want.minY < top { want.origin.y = top }
            if snap.floating.contains(where: { snap.tracked[$0].flatMap(World.unwrap) === w }) { continue }
            let onSomeDisplay = world.displays.contains { $0.visible.intersection(want).width > 100 }
            if onSomeDisplay {
                let f = w.trueFrame
                if abs(f.minX - want.minX) > 1 || abs(f.minY - want.minY) > 1 || abs(f.width - want.width) > 1 || abs(f.height - want.height) > 1 {
                    report("not-restored", step, "\(w.title) at \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)); was \(Int(want.minX)),\(Int(want.minY)) \(Int(want.width))x\(Int(want.height))")
                }
            } else if !world.displays.contains(where: { $0.visible.intersection(w.trueFrame).width > 100 }) {
                report("not-restored", step, "\(w.title) left off screen")
            }
        }
    }

    public var metrics: [String: Double] {
        ["frameSets": Double(world.frameSets), "maxFrameSetsPerRender": Double(engine.stats.maxFrameSetsPerRender),
         "windows": Double(world.allWindows.count), "simSeconds": world.now]
    }
}

/// Builds random scenarios from a seed.
public enum Generator {
    public static func scenario(seed: UInt64, steps: Int) -> Scenario {
        var rng = SeededRandom(seed: seed)
        func int(_ n: Int) -> Int { Int.random(in: 0..<n, using: &rng) }
        let startApps = (0..<(2 + int(4))).map { _ in int(Catalog.apps.count) }
        let keys = ["focusLeft", "focusRight", "focusUp", "focusDown", "moveLeft", "moveRight", "cycleWidth",
                    "cycleWidthBack", "fullWidth", "center", "tidy", "toggleLink", "stackLeft", "stackRight",
                    "popOut", "toggleTabbed", "toggleFloat", "sendToNextDisplay", "focusFirst", "focusLast", "focusColumn3", "toggleZoom", "undo", "sideBySide",
                    // Settings by shortcut: layout options that change mid-session.
                    "setting.gapBigger", "setting.gapSmaller", "setting.peekBigger", "setting.peekSmaller", "setting.centering", "setting.loop",
                    "setting.animate", "setting.newWindowWider", "setting.floatApp", "setting.stackApp"]
        var list: [Step] = []
        for _ in 0..<steps {
            let r = int(100)
            switch r {
            case 0..<28: list.append(.key(keys[int(keys.count)]))
            case 28..<36: list.append(.swipe(dx: Double(int(1600)) - 800, flick: int(2) == 0, vertical: int(6) == 0, onTitleBar: int(5) != 0))
            case 36..<38: list.append(.retitle(window: int(12)))
            case 38..<40: list.append(.tile(window: int(12), shape: int(9), byMouse: int(3) != 0))
            case 40..<43: list.append(.wheel(delta: Double(int(30)) - 15))
            case 43..<45: list.append(.zoom(window: int(12), width: int(3) == 0 ? 1 : 0.3 + Double(int(60)) / 100, menu: int(3) == 0))
            case 45..<52: list.append(.openWindow(app: int(8)))
            case 52..<56: list.append(.launch(kind: int(Catalog.apps.count)))
            case 56..<61: list.append(.close(window: int(12)))
            case 61..<67: list.append(.click(window: int(12)))
            case 67..<70: list.append(.minimize(window: int(12)))
            case 70..<72: list.append(.restoreMinimized(window: int(12)))
            case 72..<74: list.append(.hide(app: int(8)))
            case 74..<76: list.append(.unhide(app: int(8)))
            case 76..<78: list.append(.fullScreen(window: int(12)))
            case 78..<80: list.append(.quit(app: int(8)))
            case 80..<85: list.append(.drag(window: int(12), dx: Double(int(1400)) - 700, dy: Double(int(200)) - 100))
            case 85..<88: list.append(.resize(window: int(12), width: Double(300 + int(900))))
            case 88..<90: list.append(.displays(config: int(5)))
            case 90..<92: list.append(.space(int(2)))
            case 92..<94: list.append(.pause)
            case 94..<96: list.append(.resume)
            case 96..<98: list.append(.relaunch)
            default: list.append([.toggleLoop, .toggleAnimate, .floatApp(app: int(8)), .stackApp(app: int(8))][int(4)])
            }
        }
        let centering: [Centering] = [.never, .onOverflow, .always]
        return Scenario(seed: seed, displayConfig: int(5), animate: int(4) != 0, loop: int(3) != 0,
                        centering: centering[int(3)], startApps: startApps, steps: list)
    }

    /// Removes steps that aren't needed to reproduce the first failure kind.
    public static func shrink(_ scenario: Scenario, kind: String, budget: Int = 150) -> Scenario {
        var best = scenario
        var tries = 0
        var i = 0
        while i < best.steps.count, tries < budget {
            var candidate = best
            candidate.steps.remove(at: i)
            tries += 1
            let r = Runner(candidate)
            r.run()
            if r.violations.contains(where: { $0.kind == kind }) {
                best = candidate
            } else {
                i += 1
            }
        }
        // Trim everything after the failing step.
        let r = Runner(best)
        r.run()
        if let v = r.violations.first(where: { $0.kind == kind }), v.step >= 0, v.step < best.steps.count - 1 {
            best.steps = Array(best.steps.prefix(v.step + 1))
        }
        return best
    }
}

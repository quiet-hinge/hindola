import CoreGraphics
import Foundation
import HindolaCore

/// One window as the engine sees it. The real app backs this with
/// Accessibility; the simulator with a fake window.
public protocol ManagedWindow: AnyObject {
    var pid: pid_t { get }
    var bundleID: String? { get }
    var title: String { get }
    var frame: CGRect? { get }
    var isTileable: Bool { get }
    var isResizable: Bool { get }
    var isMinimized: Bool { get }
    var isFullScreen: Bool { get }
    /// The app is hidden (Cmd-H): its windows are set aside.
    var isHidden: Bool { get }
    /// False once the window is closed.
    var exists: Bool { get }
    /// Moves and resizes. `known` is the frame last set, to skip reading it
    /// back. Returns the window's real frame whenever it isn't the size
    /// asked for, since apps may refuse sizes below their minimum.
    @discardableResult
    func setFrame(_ r: CGRect, known: CGRect?) -> CGRect?
    func focus()
    func isSame(_ other: ManagedWindow) -> Bool
}

public struct AppRef {
    public var pid: pid_t
    public var bundleID: String?
    public var name: String
    /// An ordinary app with a Dock icon (not a background agent).
    public var regular: Bool

    public init(pid: pid_t, bundleID: String?, name: String, regular: Bool) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.regular = regular
    }
}

/// What an app reports about its windows.
public enum AppEvent {
    case created(ManagedWindow)
    case destroyed(ManagedWindow)
    case focused(ManagedWindow)
    case moved(ManagedWindow)
    case resized(ManagedWindow)
    case minimized(ManagedWindow)
    case restored(ManagedWindow)
    case hidden
    case shown
}

public protocol Cancellable {
    func cancel()
}

/// A left-button release: when (platform seconds) and where.
public struct MouseUp: Equatable {
    public var time: Double
    public var location: CGPoint
    /// 2 for the second click of a double-click.
    public var clickCount: Int
    public init(time: Double, location: CGPoint, clickCount: Int = 1) {
        self.time = time; self.location = location; self.clickCount = clickCount
    }
}

/// Everything the engine needs from macOS.
public protocol Platform: AnyObject {
    /// Monotonic seconds.
    var now: Double { get }
    @discardableResult
    func after(_ delay: Double, _ work: @escaping () -> Void) -> Cancellable
    func currentDisplays() -> [Display]
    /// A y position below every display, for parked windows.
    var parkY: Double { get }
    /// Pointer position, Accessibility coordinates.
    var mouseLocation: CGPoint { get }
    var mouseDown: Bool { get }
    /// The last time the left button was let go, and where (Accessibility
    /// coordinates). A zoom by double-click, the green button or the Window
    /// menu changes the window after the button is up.
    var lastMouseUp: MouseUp? { get }
    var frontmostPID: pid_t? { get }
    var trusted: Bool { get }
    var ownPID: pid_t { get }
    /// Bundle identifier prefixes whose windows never join a strip: Hindola
    /// itself (another copy of it too) and Sparkle's updater helpers, which
    /// show windows titled "Hindola" from their own processes.
    var ownBundlePrefixes: [String] { get }
    func runningApps() -> [AppRef]
    /// Starts watching an app; false while it's still launching.
    func observe(_ pid: pid_t, _ handler: @escaping (AppEvent) -> Void) -> Bool
    func stopObserving(_ pid: pid_t)
    func windows(of pid: pid_t) -> [ManagedWindow]
    func focusedWindow(of pid: pid_t) -> ManagedWindow?
    func watch(_ window: ManagedWindow)
    func unwatch(_ window: ManagedWindow)
    /// Owner of the frontmost ordinary window under a point.
    func topmostPID(at point: CGPoint) -> pid_t?
    func appName(bundleID: String) -> String
    func launch(bundleID: String)
    func enhancedUI(_ pid: pid_t) -> Bool
    func setEnhancedUI(_ pid: pid_t, _ on: Bool)
    /// False while an app is not answering Accessibility (hung or busy):
    /// an empty window list from it means nothing.
    func isResponsive(_ pid: pid_t) -> Bool
    /// Windows are about to be put back (quit, pause): wait for every app.
    func willRelease()
}

public extension Platform {
    var ownBundlePrefixes: [String] { [] }
    func isResponsive(_ pid: pid_t) -> Bool { true }
    func willRelease() {}
}

/// Saved state and the app around the engine.
public protocol EngineHost: AnyObject {
    var settings: Preferences { get }
    var projects: [Project] { get }
    var mayRun: Bool { get }
    func saveSession(_ session: Session)
    func loadSession() -> Session?
    func saveOriginals(_ frames: [OriginalFrame])
    func loadOriginals() -> [OriginalFrame]
    func clearOriginals()
    var overviewOpen: Bool { get }
    func toggleOverview()
    func toggleCheatSheet()
    /// Something the menu, overview or border shows has changed.
    func engineChanged()
    func log(_ message: String)
    /// The system asks for less motion: no glides, no coasting.
    var reduceMotion: Bool { get }
    /// How a window title is kept in saved files (sessions, projects, the
    /// crash record): only ever compared, never shown.
    func titleKey(_ title: String) -> String
    /// Changes a setting for a shortcut: saves it as if made in Settings and
    /// shows what changed.
    func change(_ setting: SettingAction, context: SettingContext)
}

public extension EngineHost {
    var reduceMotion: Bool { false }
    func titleKey(_ title: String) -> String { title }
}

public struct Session: Codable {
    public var strips: [String: Project]
    public init(strips: [String: Project]) { self.strips = strips }
}

/// Where a window was before Hindola moved it.
public struct OriginalFrame: Codable, Equatable {
    public var pid: pid_t
    public var title: String
    public var frame: CGRect
    /// Where Hindola last put the window: after a crash, windows whose titles
    /// changed (Terminal shows its size) are found by where they are.
    public var placed: CGRect?

    public init(pid: pid_t, title: String, frame: CGRect, placed: CGRect? = nil) {
        self.pid = pid
        self.title = title
        self.frame = frame
        self.placed = placed
    }

    /// The record for a window found at `frame` after a crash. Where Hindola
    /// last put it tells same-titled windows apart (two "Start Page"
    /// windows); the title breaks ties (tabs stacked in one place) and
    /// covers windows that moved.
    public static func match(_ records: [OriginalFrame], pid: pid_t, title: String, frame: CGRect) -> Int? {
        func near(_ a: CGRect?) -> Bool {
            guard let a else { return false }
            // Apps that size in whole rows and columns (Terminal) land a
            // little off the size asked, but at the place asked.
            return abs(a.minX - frame.minX) < 3 && abs(a.minY - frame.minY) < 3 && abs(a.width - frame.width) < 30
        }
        let scored = records.indices.compactMap { i -> (Int, Int)? in
            let r = records[i]
            guard r.pid == pid else { return nil }
            let score = (near(r.placed) ? 2 : 0) + (r.title == title ? 1 : 0)
            return score > 0 ? (i, score) : nil
        }
        return scored.max { $0.1 < $1.1 }.map(\.0)
    }
}

/// A display in Accessibility coordinates (origin top-left of the main
/// display, y down).
public struct Display: Equatable {
    public var id: CGDirectDisplayID
    public var name: String
    /// Stable across reboots and identical monitors, unlike the name.
    public var uuid: String
    public var frame: CGRect
    public var visible: CGRect
    public var displayClass: DisplayClass
    public var blockedLeft = false
    public var blockedRight = false

    public init(id: CGDirectDisplayID, name: String, uuid: String, frame: CGRect, visible: CGRect) {
        self.id = id
        self.name = name
        self.uuid = uuid
        self.frame = frame
        self.visible = visible
        self.displayClass = DisplayClass.classify(width: Double(visible.width), height: Double(visible.height))
    }

    /// Marks edges that touch another display: overflow must not spill there.
    public static func withNeighbours(_ list: [Display]) -> [Display] {
        var displays = list
        for i in displays.indices {
            let f = displays[i].frame
            for other in displays where other.id != displays[i].id {
                guard min(f.maxY, other.frame.maxY) - max(f.minY, other.frame.minY) > 0 else { continue }
                if abs(other.frame.minX - f.maxX) < 2 { displays[i].blockedRight = true }
                if abs(other.frame.maxX - f.minX) < 2 { displays[i].blockedLeft = true }
            }
        }
        return displays
    }
}

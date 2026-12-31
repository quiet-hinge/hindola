import Foundation

/// Displays are grouped by usable width so each kind gets sensible column
/// widths: half a laptop screen is a third of an ultrawide.
public enum DisplayClass: String, Codable, CaseIterable, Sendable {
    case laptop, desktop, ultrawide

    public static func classify(width: Double, height: Double) -> DisplayClass {
        if width >= 2400 || (height > 0 && width / height >= 2.1) { return .ultrawide }
        if width >= 1700 { return .desktop }
        return .laptop
    }

    public var label: String {
        switch self {
        case .laptop: "Laptop (under 1700 pt)"
        case .desktop: "Desktop (1700-2400 pt)"
        case .ultrawide: "Ultrawide (2400 pt+ or 21:9)"
        }
    }
}

public struct WidthProfile: Codable, Equatable, Sendable {
    /// Widths the cycle-width shortcut steps through, as fractions.
    public var presets: [Double]
    /// Width of a newly opened window.
    public var initial: Double

    public init(presets: [Double], initial: Double) {
        self.presets = presets
        self.initial = initial
    }

    public static let defaults: [DisplayClass: WidthProfile] = [
        .laptop: WidthProfile(presets: [1.0 / 3, 0.5, 2.0 / 3, 1.0], initial: 0.5),
        .desktop: WidthProfile(presets: [1.0 / 3, 0.5, 2.0 / 3, 1.0], initial: 0.5),
        .ultrawide: WidthProfile(presets: [0.25, 1.0 / 3, 0.5, 2.0 / 3], initial: 1.0 / 3),
    ]
}

/// Per-app behaviour, matched by bundle identifier.
public struct AppRule: Codable, Equatable, Identifiable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String
    /// Never tile this app's windows.
    public var float: Bool
    /// Width for new windows of this app, overriding the display default.
    public var width: Double?
    /// New windows open in the column of the app's last focused window
    /// instead of a column of their own (Messages, Finder).
    public var stack: Bool
    /// Windows whose title contains any of these (any case) float, the
    /// rest tile: a meeting window, picture in picture.
    public var floatTitles: [String]

    public init(bundleID: String, name: String, float: Bool = false, width: Double? = nil,
                stack: Bool = false, floatTitles: [String] = []) {
        self.bundleID = bundleID
        self.name = name
        self.float = float
        self.width = width
        self.stack = stack
        self.floatTitles = floatTitles
    }

    /// The rule keeps a window with this title out of the strip.
    public func floats(title: String) -> Bool {
        float || floatTitles.contains { !$0.isEmpty && title.localizedCaseInsensitiveContains($0) }
    }

    // Rules saved by an older version lack the newer fields.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? bundleID
        float = try c.decodeIfPresent(Bool.self, forKey: .float) ?? false
        width = try c.decodeIfPresent(Double.self, forKey: .width)
        stack = try c.decodeIfPresent(Bool.self, forKey: .stack) ?? false
        floatTitles = try c.decodeIfPresent([String].self, forKey: .floatTitles) ?? []
    }

    /// Utilities and panels that are better left floating.
    public static let defaults: [AppRule] = [
        AppRule(bundleID: "com.apple.calculator", name: "Calculator", float: true),
        AppRule(bundleID: "com.apple.systempreferences", name: "System Settings", float: true),
        AppRule(bundleID: "com.apple.SystemProfiler", name: "System Information", float: true),
        AppRule(bundleID: "com.apple.ColorSyncUtility", name: "ColorSync Utility", float: true),
        AppRule(bundleID: "com.apple.Stickies", name: "Stickies", float: true),
        AppRule(bundleID: "com.apple.PhotoBooth", name: "Photo Booth", float: true),
        AppRule(bundleID: "com.1password.1password", name: "1Password", float: true),
        // Meeting and picture-in-picture windows float; the apps' other windows tile.
        AppRule(bundleID: "us.zoom.xos", name: "zoom.us", floatTitles: ["Zoom Meeting", "Zoom Webinar"]),
        AppRule(bundleID: "com.microsoft.teams2", name: "Microsoft Teams", floatTitles: ["Meeting"]),
        AppRule(bundleID: "com.google.Chrome", name: "Google Chrome", floatTitles: ["Picture in picture", "Picture-in-Picture"]),
    ]
}

/// Modifier keys, stored with Carbon's bit values so they map straight onto
/// RegisterEventHotKey.
public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let command = Modifiers(rawValue: 0x0100)
    public static let shift = Modifiers(rawValue: 0x0200)
    public static let option = Modifiers(rawValue: 0x0800)
    public static let control = Modifiers(rawValue: 0x1000)

    public var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
            + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

public struct KeyCombo: Codable, Hashable, Sendable {
    /// Virtual key code (layout independent, so ⌃⌥H stays put on AZERTY).
    public var keyCode: UInt32
    public var modifiers: Modifiers

    public init(_ keyCode: UInt32, _ modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// What switching to an app (Dock, Cmd-Tab) does to the strip.
public enum AppSwitch: String, Codable, CaseIterable, Sendable {
    /// The app's window comes next to the window you were in.
    case bringNext
    /// The strip scrolls to where the window is.
    case scrollTo
}

public struct Preferences: Codable, Equatable, Sendable {
    public var layout = LayoutOptions()
    public var widths: [String: WidthProfile] = Dictionary(
        uniqueKeysWithValues: WidthProfile.defaults.map { ($0.key.rawValue, $0.value) })
    public var rules: [AppRule] = AppRule.defaults
    public var bindings: [String: [KeyCombo]] = Action.defaultBindings
    /// The modifier combination the default shortcuts are built on.
    public var hindolaKey: Modifiers = HindolaKey.standard
    /// Ids of actions whose shortcuts the user recorded (kept sorted). Changing
    /// the Hindola key re-maps every other binding and leaves these alone.
    public var customizedBindings: [String] = []
    /// Scrolling uses the Hindola key too, whatever it is.
    public var scrollWithHindolaKey = true
    /// Hold these and scroll (mouse wheel or two fingers) to move the strip.
    public var scrollModifiers: Modifiers = [.control, .option]
    public var focusBorder = false
    /// A thin bar at the bottom of the screen showing where you are on the
    /// strip, for a moment after it scrolls.
    public var stripIndicator = true
    public var borderWidth: Double = 2
    public var disabledDisplays: [String] = []
    public var restoreSession = true
    /// Glide windows into place instead of jumping.
    public var animate = true
    public var animationDuration: Double = 0.22
    /// Points the strip moves per point of finger travel.
    public var scrollSpeed: Double = 1.2
    /// How far a throw carries on after the fingers lift, in seconds of the
    /// release speed. Zero stops dead on the nearest window.
    public var coast: Double = 0.3
    /// Two-finger sideways swipe over a title bar scrolls the strip, no keys.
    public var titleBarSwipe = true
    /// Live window previews in the overview (needs Screen Recording).
    public var windowPreviews = false
    /// Other apps and the `hindola` command may drive Hindola through
    /// hindola:// links. Off until the user turns it on: a web page the
    /// browser was told to always allow could otherwise move focus.
    public var allowURLControl = false
    public var appSwitch: AppSwitch = .bringNext

    public init() {}

    public func profile(for displayClass: DisplayClass) -> WidthProfile {
        widths[displayClass.rawValue] ?? WidthProfile.defaults[displayClass]!
    }

    public func rule(for bundleID: String?) -> AppRule? {
        guard let bundleID else { return nil }
        return rules.first { $0.bundleID == bundleID }
    }

    /// The window stays out of the strip: its app floats, or its title
    /// matches one of the app's float titles.
    public func floats(bundleID: String?, title: String) -> Bool {
        rule(for: bundleID)?.floats(title: title) == true
    }

    public func combos(for action: Action) -> [KeyCombo] {
        bindings[action.id] ?? []
    }

    public func isCustomized(_ action: Action) -> Bool { customizedBindings.contains(action.id) }

    /// The user recorded (or cleared) this action's shortcuts: they stay put
    /// when the Hindola key changes.
    public mutating func record(_ combos: [KeyCombo], for action: Action) {
        bindings[action.id] = combos
        if !isCustomized(action) { customizedBindings = (customizedBindings + [action.id]).sorted() }
    }

    /// Every shortcut back to the default for the current Hindola key.
    public mutating func restoreDefaultBindings() {
        customizedBindings = []
        bindings = Action.defaultBindings(for: hindolaKey)
    }

    /// Moves to a new Hindola key: every shortcut the user hasn't recorded is
    /// re-mapped to it, and scrolling follows if it is set to. Returns false
    /// (and changes nothing) for a key that would capture plain typing.
    @discardableResult
    public mutating func setHindolaKey(_ key: Modifiers) -> Bool {
        guard HindolaKey.isValid(key) else { return false }
        hindolaKey = key
        let defaults = Action.defaultBindings(for: key)
        for action in Action.all where !isCustomized(action) { bindings[action.id] = defaults[action.id] ?? [] }
        if scrollWithHindolaKey { scrollModifiers = key }
        return true
    }

    public mutating func setScrollWithHindolaKey(_ on: Bool) {
        scrollWithHindolaKey = on
        if on { scrollModifiers = hindolaKey }
    }

    // Decode leniently so settings written by an older version still load:
    // any missing key keeps its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        layout = try c.decodeIfPresent(LayoutOptions.self, forKey: .layout) ?? d.layout
        widths = try c.decodeIfPresent([String: WidthProfile].self, forKey: .widths) ?? d.widths
        rules = try c.decodeIfPresent([AppRule].self, forKey: .rules) ?? d.rules
        let key = (try? c.decodeIfPresent(Modifiers.self, forKey: .hindolaKey)).flatMap { $0 }.flatMap { HindolaKey.isValid($0) ? $0 : nil } ?? d.hindolaKey
        hindolaKey = key
        var stored = try c.decodeIfPresent([String: [KeyCombo]].self, forKey: .bindings) ?? [:]
        let ids = Set(Action.all.map(\.id))
        if let saved = try c.decodeIfPresent([String].self, forKey: .customizedBindings) {
            customizedBindings = Array(Set(saved).intersection(ids)).sorted()
        } else {
            // Saved before the Hindola key: a binding that differs from the
            // old Control-Option default was the user's.
            let old = Action.defaultBindings(for: HindolaKey.standard)
            customizedBindings = stored.filter { ids.contains($0.key) && $0.value != (old[$0.key] ?? []) }.map(\.key).sorted()
        }
        // Anything the user didn't record follows the Hindola key (also fills in actions added later).
        let defaults = Action.defaultBindings(for: key)
        for id in ids where !customizedBindings.contains(id) { stored[id] = defaults[id] ?? [] }
        bindings = stored
        scrollModifiers = try c.decodeIfPresent(Modifiers.self, forKey: .scrollModifiers) ?? d.scrollModifiers
        scrollWithHindolaKey = try c.decodeIfPresent(Bool.self, forKey: .scrollWithHindolaKey) ?? (scrollModifiers == key)
        if scrollWithHindolaKey { scrollModifiers = key }
        focusBorder = try c.decodeIfPresent(Bool.self, forKey: .focusBorder) ?? d.focusBorder
        stripIndicator = try c.decodeIfPresent(Bool.self, forKey: .stripIndicator) ?? d.stripIndicator
        borderWidth = try c.decodeIfPresent(Double.self, forKey: .borderWidth) ?? d.borderWidth
        disabledDisplays = try c.decodeIfPresent([String].self, forKey: .disabledDisplays) ?? d.disabledDisplays
        restoreSession = try c.decodeIfPresent(Bool.self, forKey: .restoreSession) ?? d.restoreSession
        animate = try c.decodeIfPresent(Bool.self, forKey: .animate) ?? d.animate
        animationDuration = try c.decodeIfPresent(Double.self, forKey: .animationDuration) ?? d.animationDuration
        scrollSpeed = try c.decodeIfPresent(Double.self, forKey: .scrollSpeed) ?? d.scrollSpeed
        coast = try c.decodeIfPresent(Double.self, forKey: .coast) ?? d.coast
        titleBarSwipe = try c.decodeIfPresent(Bool.self, forKey: .titleBarSwipe) ?? d.titleBarSwipe
        windowPreviews = try c.decodeIfPresent(Bool.self, forKey: .windowPreviews) ?? d.windowPreviews
        allowURLControl = try c.decodeIfPresent(Bool.self, forKey: .allowURLControl) ?? d.allowURLControl
        appSwitch = (try? c.decodeIfPresent(AppSwitch.self, forKey: .appSwitch)).flatMap { $0 } ?? d.appSwitch
        clampToRanges()
    }

    /// Values a hand-edited file could push out of range come back to what
    /// Settings allows.
    mutating func clampToRanges() {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double, _ fallback: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : fallback }
        let d = Preferences()
        layout.gap = clamp(layout.gap, 0, 40, d.layout.gap)
        layout.peek = clamp(layout.peek, 1, 60, d.layout.peek)
        layout.peek = min(layout.peek, max(layout.gap, LayoutOptions.peekFloor))
        borderWidth = clamp(borderWidth, 1, 8, d.borderWidth)
        animationDuration = clamp(animationDuration, 0.1, 0.5, d.animationDuration)
        scrollSpeed = clamp(scrollSpeed, 0.5, 3, d.scrollSpeed)
        coast = clamp(coast, 0, 0.8, d.coast)
        for (key, profile) in widths {
            let presets = profile.presets.map { clamp($0, 0.1, 1, 0.5) }
            widths[key] = WidthProfile(presets: presets.isEmpty ? [0.5] : presets, initial: clamp(profile.initial, 0.1, 1, 0.5))
        }
        for i in rules.indices { if let w = rules[i].width { rules[i].width = clamp(w, 0.1, 1, 0.5) } }
    }
}

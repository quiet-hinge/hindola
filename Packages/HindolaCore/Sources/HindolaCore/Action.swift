import Foundation

/// Everything a shortcut, the menu, the URL scheme or the CLI can ask for.
public enum Action: Hashable, Sendable {
    case focusLeft, focusRight, focusUp, focusDown
    case moveLeft, moveRight, moveUp, moveDown
    case focusFirst, focusLast
    case focusColumn(Int)
    case cycleWidth, cycleWidthBack, sideBySide, fullWidth, toggleZoom, center, tidy, undo
    case stackLeft, stackRight, popOut, toggleTabbed, toggleLink
    case toggleFloat, sendToNextDisplay
    case overview, cheatSheet, togglePaused
    case openProject(Int)
    /// Changes an option from Settings: toggles it or steps through its values.
    case setting(SettingAction)

    public static let fixed: [Action] = [
        .focusLeft, .focusRight, .focusUp, .focusDown,
        .moveLeft, .moveRight, .moveUp, .moveDown,
        .focusFirst, .focusLast,
        .cycleWidth, .cycleWidthBack, .sideBySide, .fullWidth, .toggleZoom, .center, .tidy, .undo,
        .stackLeft, .stackRight, .popOut, .toggleTabbed, .toggleLink,
        .toggleFloat, .sendToNextDisplay,
        .overview, .cheatSheet, .togglePaused,
    ]

    /// The Settings group: no shortcut by default.
    public static let settings: [Action] = SettingAction.allCases.map { .setting($0) }

    public static let all: [Action] =
        fixed + (1...9).map { .focusColumn($0) } + (1...9).map { .openProject($0) } + settings

    public var id: String {
        switch self {
        case .focusColumn(let n): "focusColumn\(n)"
        case .openProject(let n): "openProject\(n)"
        case .setting(let s): "setting.\(s.rawValue)"
        default: String(describing: self)
        }
    }

    public init?(id: String) {
        guard let match = Action.all.first(where: { $0.id == id }) else { return nil }
        self = match
    }

    public var title: String {
        switch self {
        case .focusLeft: "Focus left"
        case .focusRight: "Focus right"
        case .focusUp: "Focus up in stack"
        case .focusDown: "Focus down in stack"
        case .moveLeft: "Move column left"
        case .moveRight: "Move column right"
        case .moveUp: "Move window up in stack"
        case .moveDown: "Move window down in stack"
        case .focusFirst: "Focus first column"
        case .focusLast: "Focus last column"
        case .focusColumn(let n): "Focus column \(n)"
        case .cycleWidth: "Next width"
        case .cycleWidthBack: "Previous width"
        case .sideBySide: "Side by side: this window and the next at half width"
        case .fullWidth: "Full width"
        case .toggleZoom: "Zoom: fill the screen with this window"
        case .center: "Centre column"
        case .tidy: "Tidy: every column to the default width"
        case .undo: "Undo last layout change"
        case .toggleLink: "Link to the column on the right"
        case .stackLeft: "Stack into left column"
        case .stackRight: "Stack into right column"
        case .popOut: "Pop out of stack"
        case .toggleTabbed: "Stacked / tabbed column"
        case .toggleFloat: "Float / tile window"
        case .sendToNextDisplay: "Send to next display"
        case .overview: "Overview"
        case .cheatSheet: "Shortcut sheet"
        case .togglePaused: "Pause / resume"
        case .openProject(let n): "Open project \(n)"
        case .setting(let s): s.title
        }
    }

    public var group: String {
        switch self {
        case .focusLeft, .focusRight, .focusUp, .focusDown, .focusFirst, .focusLast, .focusColumn: "Focus"
        case .moveLeft, .moveRight, .moveUp, .moveDown, .stackLeft, .stackRight, .popOut, .toggleLink, .sendToNextDisplay: "Move"
        case .cycleWidth, .cycleWidthBack, .sideBySide, .fullWidth, .toggleZoom, .center, .tidy, .undo, .toggleTabbed, .toggleFloat: "Size and mode"
        case .overview, .cheatSheet, .togglePaused, .openProject: "Hindola"
        case .setting: "Settings"
        }
    }

    // Virtual key codes (kVK_ANSI_*).
    private static let keys: [String: UInt32] = [
        "H": 4, "J": 38, "K": 40, "L": 37, "R": 15, "F": 3, "C": 8, "T": 17, "N": 45,
        "O": 31, "P": 35, "S": 1, "U": 32, "G": 5, "Z": 6, "=": 24, "Q": 12, "/": 44, "[": 33, "]": 30, ",": 43, ".": 47,
        "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119,
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,
    ]

    /// The shortcuts out of the box with the Hindola key at its standard
    /// Control-Option.
    public static let defaultBindings: [String: [KeyCombo]] = defaultBindings(for: HindolaKey.standard)

    /// Every default shortcut, relative to the Hindola key: the key itself,
    /// the key with Shift, and for projects the key with one more modifier.
    public static func defaultBindings(for key: Modifiers) -> [String: [KeyCombo]] {
        let base = key
        let shifted = HindolaKey.shifted(key)
        func k(_ key: String, _ m: Modifiers) -> KeyCombo { KeyCombo(keys[key]!, m) }
        var b: [Action: [KeyCombo]] = [
            .focusLeft: [k("H", base), k("left", base)],
            .focusRight: [k("L", base), k("right", base)],
            .focusUp: [k("K", base), k("up", base)],
            .focusDown: [k("J", base), k("down", base)],
            .moveLeft: [k("H", shifted), k("left", shifted)],
            .moveRight: [k("L", shifted), k("right", shifted)],
            .moveUp: [k("K", shifted), k("up", shifted)],
            .moveDown: [k("J", shifted), k("down", shifted)],
            .focusFirst: [k("home", base), k(",", base)],
            .focusLast: [k("end", base), k(".", base)],
            .cycleWidth: [k("R", base)],
            .cycleWidthBack: [k("R", shifted)],
            .sideBySide: [k("S", base)],
            .fullWidth: [k("F", base)],
            .toggleZoom: [k("Z", base)],
            .center: [k("C", base)],
            .tidy: [k("=", base)],
            .undo: [k("U", base)],
            .toggleLink: [k("G", base)],
            .stackLeft: [k("[", base)],
            .stackRight: [k("]", base)],
            .popOut: [k("]", shifted)],
            .toggleTabbed: [k("T", base)],
            .toggleFloat: [k("T", shifted)],
            .sendToNextDisplay: [k("N", base)],
            .overview: [k("O", base)],
            .cheatSheet: [k("/", base)],
            .togglePaused: [k("P", shifted)],
        ]
        for n in 1...9 {
            b[.focusColumn(n)] = [k("\(n)", base)]
            b[.openProject(n)] = [k("\(n)", HindolaKey.projects(key))]
        }
        return Dictionary(uniqueKeysWithValues: b.map { ($0.key.id, $0.value) })
    }
}

import Foundation

/// A named strip you can call back with one shortcut: Hindola launches the
/// apps that aren't running and lays their windows out in this order.
public struct Project: Codable, Equatable, Identifiable, Sendable {
    public struct Slot: Codable, Equatable, Sendable {
        public var bundleID: String
        public var appName: String
        /// Window title when saved; used to pick between several windows of
        /// the same app. Matching falls back to any window of the app.
        public var title: String?
        public var width: Double
        /// Slots sharing a group number stack in one column.
        public var column: Int
        /// The column is linked to the next one.
        public var linked: Bool?

        public init(bundleID: String, appName: String, title: String?, width: Double, column: Int, linked: Bool? = nil) {
            self.bundleID = bundleID
            self.appName = appName
            self.title = title
            self.width = width
            self.column = column
            self.linked = linked
        }
    }

    public var id: UUID
    public var name: String
    public var slots: [Slot]

    public init(id: UUID = UUID(), name: String, slots: [Slot]) {
        self.id = id
        self.name = name
        self.slots = slots
    }

    public var bundleIDs: [String] {
        var seen = Set<String>()
        return slots.map(\.bundleID).filter { seen.insert($0).inserted }
    }
}

/// A window as the matcher sees it.
public struct WindowInfo: Equatable, Sendable {
    public var id: WindowID
    public var bundleID: String
    public var title: String

    public init(id: WindowID, bundleID: String, title: String) {
        self.id = id
        self.bundleID = bundleID
        self.title = title
    }
}

public enum ProjectMatcher {
    /// Assigns windows to slots: exact title first, then any unclaimed window
    /// of the same app. Returns slot index to window; unmatched slots are
    /// missing (their app may still be launching).
    public static func match(_ project: Project, windows: [WindowInfo]) -> [Int: WindowID] {
        var claimed = Set<WindowID>()
        var result: [Int: WindowID] = [:]
        for (i, slot) in project.slots.enumerated() {
            if let title = slot.title, !title.isEmpty,
               let w = windows.first(where: { $0.bundleID == slot.bundleID && $0.title == title && !claimed.contains($0.id) }) {
                result[i] = w.id
                claimed.insert(w.id)
            }
        }
        for (i, slot) in project.slots.enumerated() where result[i] == nil {
            if let w = windows.first(where: { $0.bundleID == slot.bundleID && !claimed.contains($0.id) }) {
                result[i] = w.id
                claimed.insert(w.id)
            }
        }
        return result
    }

    /// Builds the columns for a project from matched windows, in slot order.
    public static func columns(_ project: Project, matched: [Int: WindowID]) -> [Column] {
        var columns: [Column] = []
        var groupIndex: [Int: Int] = [:]
        for (i, slot) in project.slots.enumerated() {
            guard let id = matched[i] else { continue }
            if let c = groupIndex[slot.column] {
                columns[c].windows.append(id)
                columns[c].linked = columns[c].linked || slot.linked == true
            } else {
                groupIndex[slot.column] = columns.count
                columns.append(Column(windows: [id], width: slot.width, linked: slot.linked == true))
            }
        }
        if let last = columns.indices.last { columns[last].linked = false }
        return columns
    }

    /// Captures a strip as a project.
    public static func capture(name: String, strip: Strip, info: (WindowID) -> WindowInfo?, appName: (String) -> String) -> Project {
        var slots: [Project.Slot] = []
        for (c, column) in strip.columns.enumerated() {
            for id in column.windows {
                guard let w = info(id) else { continue }
                slots.append(.init(bundleID: w.bundleID, appName: appName(w.bundleID), title: w.title,
                                   width: column.width, column: c, linked: column.linked ? true : nil))
            }
        }
        return Project(name: name, slots: slots)
    }
}

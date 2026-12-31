import Foundation

/// Engine-assigned identifier for a managed window.
public typealias WindowID = Int

public enum ColumnMode: String, Codable, Sendable {
    /// Windows share the column height, top to bottom.
    case stacked
    /// Only the active window is shown; the others wait behind it.
    case tabbed
}

/// One column of the strip: one or more windows sharing a width.
public struct Column: Codable, Equatable, Sendable {
    public var windows: [WindowID]
    public var active: Int
    /// Width as a fraction of the display's usable width.
    public var width: Double
    public var mode: ColumnMode
    /// Linked to the column on its right: they move and open together.
    public var linked: Bool

    public init(windows: [WindowID], width: Double, mode: ColumnMode = .stacked, linked: Bool = false) {
        self.windows = windows
        self.active = 0
        self.width = width
        self.mode = mode
        self.linked = linked
    }

    public var activeWindow: WindowID { windows[min(max(active, 0), windows.count - 1)] }
}

/// The horizontal strip of columns on one display. Pure value type: the engine
/// mutates it, then asks `Layout` for frames.
public struct Strip: Codable, Equatable, Sendable {
    public var columns: [Column] = []
    /// Index of the focused column.
    public var focus: Int = 0
    /// Horizontal scroll position in points (strip coordinates).
    public var offset: Double = 0

    public init(columns: [Column] = [], focus: Int = 0) {
        self.columns = columns
        self.focus = focus
    }

    public var isEmpty: Bool { columns.isEmpty }
    public var windowIDs: [WindowID] { columns.flatMap(\.windows) }

    public var focusedWindow: WindowID? {
        columns.indices.contains(focus) ? columns[focus].activeWindow : nil
    }

    public func locate(_ id: WindowID) -> (column: Int, row: Int)? {
        for (c, column) in columns.enumerated() {
            if let r = column.windows.firstIndex(of: id) { return (c, r) }
        }
        return nil
    }

    public func contains(_ id: WindowID) -> Bool { locate(id) != nil }

    /// The run of linked columns that includes `index`.
    public func group(of index: Int) -> ClosedRange<Int> {
        guard columns.indices.contains(index) else { return index...index }
        var a = index, b = index
        while a > 0, columns[a - 1].linked { a -= 1 }
        while b < columns.count - 1, columns[b].linked { b += 1 }
        return a...b
    }

    // MARK: Membership

    /// Adds a window in its own column. By default it goes right of the focused
    /// column (after its linked group), so opening a window never resizes the others.
    public mutating func insert(_ id: WindowID, width: Double, at index: Int? = nil, focus takeFocus: Bool = true) {
        guard !contains(id) else { return }
        let fallback = columns.isEmpty ? 0 : group(of: focus).upperBound + 1
        let i = min(max(index ?? fallback, 0), columns.count)
        columns.insert(Column(windows: [id], width: width), at: i)
        if takeFocus || columns.count == 1 { focus = i } else if i <= focus { focus += 1 }
    }

    /// Removes a column, keeping links honest: a column linked to the one
    /// removed is linked to whatever follows only if the removed one was too.
    private mutating func removeColumn(at c: Int) {
        if c > 0, !columns[c].linked { columns[c - 1].linked = false }
        columns.remove(at: c)
        if let last = columns.indices.last { columns[last].linked = false }
    }

    /// Removes a window. Its column closes when empty; focus moves to the left
    /// neighbour, the way closing a tab lands on the previous one.
    @discardableResult
    public mutating func remove(_ id: WindowID) -> Bool {
        guard let (c, r) = locate(id) else { return false }
        columns[c].windows.remove(at: r)
        if columns[c].windows.isEmpty {
            removeColumn(at: c)
            if c <= focus { focus -= 1 }
            focus = max(0, min(focus, columns.count - 1))
        } else {
            if r < columns[c].active { columns[c].active -= 1 }
            columns[c].active = min(columns[c].active, columns[c].windows.count - 1)
        }
        return true
    }

    /// An earlier arrangement brought back over the current one (undo).
    /// Windows that have gone since are skipped; windows that came since
    /// keep their place: in the column they share with an older window,
    /// or in a column of their own after their left-hand neighbour.
    public static func restoring(_ old: Strip, over current: Strip) -> Strip {
        var strip = old
        for id in old.windowIDs where !current.contains(id) { strip.remove(id) }
        let focused = strip.focusedWindow
        for (c, column) in current.columns.enumerated() {
            for id in column.windows where !strip.contains(id) {
                strip.keep(id, from: current, column: c)
            }
        }
        if let focused { strip.focus(window: focused) }
        strip.offset = current.offset
        return strip
    }

    /// Places a window that is new since an earlier arrangement as it is in `current`.
    private mutating func keep(_ id: WindowID, from current: Strip, column c: Int) {
        let column = current.columns[c]
        if let mate = column.windows.first(where: { contains($0) }), let (t, _) = locate(mate) {
            columns[t].windows.append(id)
            return
        }
        let left = current.columns[..<c].reversed().flatMap(\.windows).first { contains($0) }
        let index = left.flatMap { locate($0) }.map { $0.column + 1 } ?? 0
        var added = Column(windows: [id], width: column.width, mode: column.mode)
        // Inside a linked group it joins the group, as a drop does.
        added.linked = index > 0 && index < columns.count && columns[index - 1].linked
        columns.insert(added, at: index)
    }

    // MARK: Focus

    public mutating func focus(window id: WindowID) {
        guard let (c, r) = locate(id) else { return }
        focus = c
        columns[c].active = r
    }

    /// With `wrap`, stepping past either end comes round to the other.
    public mutating func focusColumn(by delta: Int, wrap: Bool = false) {
        guard !columns.isEmpty else { return }
        let n = columns.count
        focus = wrap ? ((focus + delta) % n + n) % n : min(max(focus + delta, 0), n - 1)
    }

    public mutating func focusColumn(at index: Int) {
        guard columns.indices.contains(index) else { return }
        focus = index
    }

    public mutating func focusRow(by delta: Int) {
        guard columns.indices.contains(focus) else { return }
        let n = columns[focus].windows.count
        columns[focus].active = min(max(columns[focus].active + delta, 0), n - 1)
    }

    // MARK: Moving

    /// Moves the focused column (with any columns linked to it) one place
    /// left or right, past the neighbouring group. With `wrap`, a group at
    /// the end goes round to the other end. Focus follows.
    public mutating func moveColumn(by delta: Int, wrap: Bool = false) {
        guard columns.indices.contains(focus), delta != 0 else { return }
        let g = group(of: focus)
        let inGroup = focus - g.lowerBound
        let moved = Array(columns[g])
        if delta < 0 {
            if g.lowerBound == 0 {
                guard wrap, g.count < columns.count else { return }
                columns.removeSubrange(g)
                columns.append(contentsOf: moved)
                focus = columns.count - moved.count + inGroup
                return
            }
            let left = group(of: g.lowerBound - 1)
            columns.replaceSubrange(left.lowerBound...g.upperBound, with: moved + Array(columns[left]))
            focus = left.lowerBound + inGroup
        } else {
            if g.upperBound == columns.count - 1 {
                guard wrap, g.count < columns.count else { return }
                columns.removeSubrange(g)
                columns.insert(contentsOf: moved, at: 0)
                focus = inGroup
                return
            }
            let right = group(of: g.upperBound + 1)
            let others = Array(columns[right])
            columns.replaceSubrange(g.lowerBound...right.upperBound, with: others + moved)
            focus = g.lowerBound + others.count + inGroup
        }
    }

    /// Moves the focused window up or down inside its column.
    public mutating func moveRow(by delta: Int) {
        guard columns.indices.contains(focus) else { return }
        let r = columns[focus].active, t = r + delta
        guard columns[focus].windows.indices.contains(t) else { return }
        columns[focus].windows.swapAt(r, t)
        columns[focus].active = t
    }

    /// Puts a window in its own column at `index` (drag and drop). Dropped
    /// inside a linked group, it joins the group.
    public mutating func place(_ id: WindowID, asColumnAt index: Int) {
        guard let (c, r) = locate(id) else { return }
        var column = columns[c]
        var target = index
        if column.windows.count == 1 {
            removeColumn(at: c)
            if c < target { target -= 1 }
        } else {
            columns[c].windows.remove(at: r)
            if r < columns[c].active { columns[c].active -= 1 }
            columns[c].active = min(columns[c].active, columns[c].windows.count - 1)
            column = Column(windows: [id], width: column.width)
        }
        target = min(max(target, 0), columns.count)
        column.linked = target > 0 && target < columns.count && columns[target - 1].linked
        columns.insert(column, at: target)
        focus = target
    }

    /// Moves a window into another column, below its windows.
    public mutating func stack(_ id: WindowID, onto targetColumn: Int) {
        guard let (c, _) = locate(id), c != targetColumn, columns.indices.contains(targetColumn) else { return }
        let anchor = columns[targetColumn].activeWindow
        remove(id)
        guard let (t, _) = locate(anchor) else { return }
        columns[t].windows.append(id)
        columns[t].active = columns[t].windows.count - 1
        focus = t
    }

    /// Moves the focused window into the neighbouring column (stacking it).
    public mutating func stack(into delta: Int) {
        guard columns.indices.contains(focus), columns.indices.contains(focus + delta) else { return }
        stack(columns[focus].activeWindow, onto: focus + delta)
    }

    /// Takes the focused window out of a stack into its own column to the right.
    public mutating func popOut() {
        guard columns.indices.contains(focus), columns[focus].windows.count > 1 else { return }
        place(columns[focus].activeWindow, asColumnAt: focus + 1)
    }

    /// Links the focused column to its right-hand neighbour, or unlinks it.
    public mutating func toggleLink() {
        guard columns.indices.contains(focus), focus < columns.count - 1 else { return }
        columns[focus].linked.toggle()
    }

    // MARK: Width and mode

    public mutating func setWidth(_ width: Double) {
        guard columns.indices.contains(focus) else { return }
        columns[focus].width = min(max(width, 0.1), 1.0)
    }

    /// Every column back to one width.
    public mutating func setAllWidths(_ width: Double) {
        for i in columns.indices { columns[i].width = min(max(width, 0.1), 1.0) }
    }

    /// Steps through the presets, from the nearest one to the current width.
    public mutating func cycleWidth(presets: [Double], backwards: Bool = false) {
        guard columns.indices.contains(focus), !presets.isEmpty else { return }
        let sorted = presets.sorted()
        let w = columns[focus].width
        let next: Double
        if backwards {
            next = sorted.last { $0 < w - 0.005 } ?? sorted.last!
        } else {
            next = sorted.first { $0 > w + 0.005 } ?? sorted.first!
        }
        columns[focus].width = next
    }

    /// The focused column and its neighbour (the next one, else the previous)
    /// both to `width`. Returns the left-hand column of the pair, or nil when
    /// the strip has no second column.
    public mutating func sideBySide(width: Double) -> Int? {
        guard columns.indices.contains(focus), columns.count >= 2 else { return nil }
        let partner = focus < columns.count - 1 ? focus + 1 : focus - 1
        let w = min(max(width, 0.1), 1.0)
        columns[focus].width = w
        columns[partner].width = w
        return min(focus, partner)
    }

    public mutating func toggleMode() {
        guard columns.indices.contains(focus) else { return }
        columns[focus].mode = columns[focus].mode == .stacked ? .tabbed : .stacked
    }
}

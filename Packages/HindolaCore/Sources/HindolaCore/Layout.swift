import CoreGraphics

public enum Centering: String, Codable, CaseIterable, Sendable {
    /// Scroll just enough to bring the focused column into view.
    case never
    /// Keep the focused column in the middle of the screen.
    case always
    /// Leave the view alone while the column is visible; centre it when it isn't.
    case onOverflow
}

public struct LayoutOptions: Codable, Equatable, Sendable {
    public var gap: Double = 10
    /// How much of an off-screen column stays visible at the screen edge.
    public var peek: Double = 8
    /// The peek as laid out: never wider than the gap, so the sliver of an
    /// off-screen window can't cover the next window, except that the cap
    /// never goes under 8 pt. A smaller sliver lets an app that rounds its
    /// width (Terminal, whole characters) land wholly off screen, and macOS
    /// pulls such a window back 40 pt over its neighbour; a few points of
    /// overlap at tiny gaps is the lesser evil (Avi, 2026-10-25).
    public static let peekFloor = 8.0
    public var effectivePeek: Double { max(1, min(peek, max(gap, Self.peekFloor))) }
    public var centering: Centering = .never
    /// The strip is a loop: past the last column comes the first again.
    public var loop: Bool = true

    public init(gap: Double = 10, peek: Double = 8, centering: Centering = .never, loop: Bool = true) {
        self.gap = gap
        self.peek = peek
        self.centering = centering
        self.loop = loop
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gap = try c.decodeIfPresent(Double.self, forKey: .gap) ?? 10
        peek = try c.decodeIfPresent(Double.self, forKey: .peek) ?? 8
        centering = try c.decodeIfPresent(Centering.self, forKey: .centering) ?? .never
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? true
    }
}

public struct Placement: Equatable, Sendable {
    public var frame: CGRect
    /// Parked out of sight (a tab behind the active one, or a column that
    /// would spill onto a neighbouring display).
    public var hidden: Bool
}

/// Turns a strip into window frames. All rectangles use the Accessibility
/// coordinate space: origin at the top-left of the main display, y down.
public enum Layout {
    public static func columnWidth(_ fraction: Double, usable: Double, gap: Double) -> Double {
        max(1, (fraction * (usable - gap) - gap).rounded())
    }

    /// Column positions in strip space (before scrolling).
    public static func spans(_ strip: Strip, viewportWidth vw: Double, gap: Double) -> [(x: Double, width: Double)] {
        var x = gap
        return strip.columns.map { column in
            let w = columnWidth(column.width, usable: vw, gap: gap)
            defer { x += w + gap }
            return (x, w)
        }
    }

    public static func stripWidth(_ strip: Strip, viewportWidth vw: Double, gap: Double) -> Double {
        guard let last = spans(strip, viewportWidth: vw, gap: gap).last else { return 0 }
        return last.x + last.width + gap
    }

    /// Length of one turn of the loop: the first column follows the last
    /// after one gap.
    static func period(_ strip: Strip, viewportWidth vw: Double, gap: Double) -> Double {
        stripWidth(strip, viewportWidth: vw, gap: gap) - gap
    }

    /// The loop only shows when the strip is longer than the screen;
    /// a strip that fits stays still.
    public static func loops(_ strip: Strip, viewportWidth vw: Double, options: LayoutOptions) -> Bool {
        options.loop && strip.columns.count > 1 && period(strip, viewportWidth: vw, gap: options.gap) > vw
    }

    /// Column positions relative to the left edge of the screen. In a loop
    /// each column takes the copy whose centre is nearest the middle.
    public static func onScreen(_ strip: Strip, viewportWidth vw: Double, options: LayoutOptions) -> [(x: Double, width: Double)] {
        let all = spans(strip, viewportWidth: vw, gap: options.gap)
        guard loops(strip, viewportWidth: vw, options: options) else {
            return all.map { ($0.x - strip.offset, $0.width) }
        }
        let p = period(strip, viewportWidth: vw, gap: options.gap)
        return all.map { s in
            var x = s.x - strip.offset
            x -= p * ((x + s.width / 2 - (vw / 2 - p / 2)) / p).rounded(.down)
            return (x, s.width)
        }
    }

    /// Scrolls so the focused column is visible, following the centering option.
    public static func reveal(_ strip: inout Strip, viewportWidth vw: Double, options: LayoutOptions) {
        let all = onScreen(strip, viewportWidth: vw, options: options)
        guard all.indices.contains(strip.focus) else { strip.offset = 0; return }
        let s = all[strip.focus], gap = options.gap
        let visible = s.x - gap >= -0.5 && s.x + s.width + gap <= vw + 0.5
        var centered = false
        if s.width + 2 * gap >= vw {
            strip.offset += s.x - gap
        } else {
            switch options.centering {
            case .always:
                strip.offset += s.x + s.width / 2 - vw / 2
                centered = true
            case .onOverflow:
                if !visible { strip.offset += s.x + s.width / 2 - vw / 2 }
            case .never:
                if s.x - gap < 0 {
                    strip.offset += s.x - gap
                } else if s.x + s.width + gap > vw {
                    strip.offset += s.x + s.width + gap - vw
                }
            }
        }
        settle(&strip, viewportWidth: vw, options: options, clamped: !centered)
    }

    /// Centres the focused column once, whatever the centering option.
    public static func center(_ strip: inout Strip, viewportWidth vw: Double, options: LayoutOptions) {
        let all = onScreen(strip, viewportWidth: vw, options: options)
        guard all.indices.contains(strip.focus) else { return }
        let s = all[strip.focus]
        strip.offset += s.x + s.width / 2 - vw / 2
        settle(&strip, viewportWidth: vw, options: options, clamped: false)
    }

    /// In a loop, keeps the offset within one turn; otherwise keeps the
    /// strip from scrolling past its first or last column.
    public static func settle(_ strip: inout Strip, viewportWidth vw: Double, options: LayoutOptions, clamped: Bool = true) {
        if loops(strip, viewportWidth: vw, options: options) {
            let p = period(strip, viewportWidth: vw, gap: options.gap)
            strip.offset = strip.offset.truncatingRemainder(dividingBy: p)
            if strip.offset < 0 { strip.offset += p }
        } else if clamped {
            let total = stripWidth(strip, viewportWidth: vw, gap: options.gap)
            strip.offset = min(max(strip.offset, 0), max(0, total - vw))
        }
    }

    /// The column whose centre is nearest the middle of the screen, used to
    /// settle after a free scroll.
    public static func nearestColumn(_ strip: Strip, viewportWidth vw: Double, options: LayoutOptions) -> Int? {
        onScreen(strip, viewportWidth: vw, options: options).enumerated()
            .min { abs($0.element.x + $0.element.width / 2 - vw / 2) < abs($1.element.x + $1.element.width / 2 - vw / 2) }?
            .offset
    }

    /// The shapes macOS's own tiling gives a window (screen edge drag,
    /// Window > Move & Resize): halves, quarters and fill of the usable area.
    public static func tileShapes(in v: CGRect) -> [CGRect] {
        let w = v.width / 2, h = v.height / 2
        return [
            v,
            CGRect(x: v.minX, y: v.minY, width: w, height: v.height),
            CGRect(x: v.midX, y: v.minY, width: w, height: v.height),
            CGRect(x: v.minX, y: v.minY, width: v.width, height: h),
            CGRect(x: v.minX, y: v.midY, width: v.width, height: h),
            CGRect(x: v.minX, y: v.minY, width: w, height: h),
            CGRect(x: v.midX, y: v.minY, width: w, height: h),
            CGRect(x: v.minX, y: v.midY, width: w, height: h),
            CGRect(x: v.midX, y: v.midY, width: w, height: h),
        ]
    }

    /// The macOS tile shape a frame sits in, every edge within `tolerance`.
    /// With `orLarger`, a frame at a tile's corner that is bigger than the
    /// tile also counts: an app whose minimum size won't fit it.
    public static func tileShape(of frame: CGRect, in visible: CGRect, tolerance: CGFloat = 6, orLarger: Bool = false) -> CGRect? {
        func fits(_ size: CGFloat, _ tile: CGFloat) -> Bool {
            abs(size - tile) <= tolerance || (orLarger && size > tile)
        }
        return tileShapes(in: visible).first { t in
            abs(t.minX - frame.minX) <= tolerance && abs(t.minY - frame.minY) <= tolerance
                && fits(frame.width, t.width) && fits(frame.height, t.height)
        }
    }

    /// Frames for every window in the strip.
    /// - Parameters:
    ///   - viewport: the display's usable area (menu bar and Dock removed).
    ///   - blockedLeft/blockedRight: another display touches that edge, so
    ///     columns past it are parked instead of peeking onto that display.
    ///   - parkY: a y position below every display, for parked windows.
    public static func placements(
        _ strip: Strip, viewport: CGRect, options: LayoutOptions,
        blockedLeft: Bool = false, blockedRight: Bool = false, parkY: Double,
        minimumHeights: [WindowID: Double] = [:]
    ) -> [WindowID: Placement] {
        let gap = options.gap
        let vw = Double(viewport.width)
        let peek = options.effectivePeek
        let top = Double(viewport.minY) + gap
        let height = Double(viewport.height) - 2 * gap
        var result: [WindowID: Placement] = [:]

        for (column, span) in zip(strip.columns, onScreen(strip, viewportWidth: vw, options: options)) {
            var x = Double(viewport.minX) + span.x
            let w = span.width
            let pastRight = x + w > Double(viewport.maxX) + 0.5
            let pastLeft = x < Double(viewport.minX) - 0.5
            var parked = false
            if (pastRight && blockedRight) || (pastLeft && blockedLeft) {
                parked = true
                x = pastRight ? Double(viewport.maxX) - w : Double(viewport.minX)
            } else if x >= Double(viewport.maxX) - peek {
                x = Double(viewport.maxX) - peek
            } else if x + w <= Double(viewport.minX) + peek {
                x = Double(viewport.minX) - w + peek
            }

            func park(_ frame: CGRect) -> CGRect {
                CGRect(x: frame.minX, y: parkY, width: frame.width, height: frame.height)
            }

            // Windows that won't shrink below a height get it; the rest share
            // what's left. If they can't all fit, show the column as tabs
            // rather than let windows overlap.
            var heights: [Double] = []
            var mode = column.mode
            if mode == .stacked, column.windows.count > 1 {
                let n = Double(column.windows.count)
                let available = height - gap * (n - 1)
                let mins = column.windows.map { minimumHeights[$0] ?? 0 }
                // Windows whose minimum is more than an equal share get their
                // minimum; the others share the rest, which can push more of
                // them over their own minimum.
                var fixed = Set<Int>()
                var share = (available / n).rounded(.down)
                while true {
                    let rest = available - fixed.reduce(0) { $0 + mins[$1] }
                    let others = Double(mins.count - fixed.count)
                    share = others > 0 ? (rest / others).rounded(.down) : 0
                    let more = mins.indices.filter { !fixed.contains($0) && mins[$0] > share }
                    if more.isEmpty { break }
                    fixed.formUnion(more)
                }
                let others = Double(mins.count - fixed.count)
                if fixed.isEmpty {
                    heights = Array(repeating: max(40, share), count: mins.count)
                } else if others > 0 ? share >= 40 : available - fixed.reduce(0, { $0 + mins[$1] }) >= 0 {
                    heights = mins.indices.map { fixed.contains($0) ? mins[$0] : share }
                } else {
                    mode = .tabbed
                }
            }

            switch mode {
            case .tabbed:
                let frame = CGRect(x: x, y: top, width: w, height: height)
                for (i, id) in column.windows.enumerated() {
                    let hidden = parked || i != column.active
                    result[id] = Placement(frame: hidden ? park(frame) : frame, hidden: hidden)
                }
            case .stacked:
                if heights.isEmpty { heights = [height] }
                var y = top
                for (i, id) in column.windows.enumerated() {
                    let frame = CGRect(x: x, y: y, width: w, height: heights[min(i, heights.count - 1)])
                    y += frame.height + gap
                    result[id] = Placement(frame: parked ? park(frame) : frame, hidden: parked)
                }
            }
        }
        return result
    }
}

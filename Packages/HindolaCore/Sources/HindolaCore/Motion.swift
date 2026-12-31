import Foundation

/// The physics of the strip: easing, throws and where they come to rest.
public enum Motion {
    /// Fast start, gentle stop.
    public static func easeOut(_ t: Double) -> Double {
        let u = 1 - min(max(t, 0), 1)
        return 1 - u * u * u
    }

    /// Distance from `from` to `to`. On a loop, the short way round.
    public static func delta(from: Double, to: Double, period: Double?) -> Double {
        let d = to - from
        guard let p = period, p > 0 else { return d }
        var r = d.truncatingRemainder(dividingBy: p)
        if r > p / 2 { r -= p } else if r < -p / 2 { r += p }
        return r
    }

    /// How long an ease-out takes to cover `distance` if it starts at
    /// `velocity` (points per second), so a throw carries on at the speed
    /// the fingers left it.
    public static func duration(distance: Double, velocity: Double, minimum: Double = 0.18, maximum: Double = 0.9) -> Double {
        guard abs(velocity) > 1 else { return min(max(0.25, minimum), maximum) }
        return min(max(3 * abs(distance) / abs(velocity), minimum), maximum)
    }

    /// Where a throw from `offset` at `velocity` comes to rest: the column
    /// nearest the projected stop, centred. `coast` is how far the strip
    /// carries on, in seconds of the release speed.
    public static func settle(
        _ strip: Strip, viewportWidth vw: Double, options: LayoutOptions,
        velocity: Double, coast: Double
    ) -> (column: Int, offset: Double)? {
        guard !strip.isEmpty else { return nil }
        var projected = strip
        projected.offset = strip.offset + velocity * coast
        let looping = Layout.loops(strip, viewportWidth: vw, options: options)
        if !looping {
            Layout.settle(&projected, viewportWidth: vw, options: options, clamped: true)
        }
        guard var column = Layout.nearestColumn(projected, viewportWidth: vw, options: options) else { return nil }
        let end = max(0, Layout.stripWidth(strip, viewportWidth: vw, gap: options.gap) - vw)
        if !looping, end > 1 {
            // Thrown against an end: rest on the end column itself.
            if projected.offset >= end - 0.5 { column = strip.columns.count - 1 }
            if projected.offset <= 0.5 { column = 0 }
        }
        var rest = projected
        rest.focus = column
        Layout.center(&rest, viewportWidth: vw, options: options)
        if looping {
            // Keep the raw (unwrapped) value so a long throw spins the whole way.
            let period = Layout.stripWidth(strip, viewportWidth: vw, gap: options.gap) - options.gap
            let target = projected.offset + delta(from: projected.offset, to: rest.offset, period: period)
            return (column, target)
        }
        Layout.settle(&rest, viewportWidth: vw, options: options, clamped: true)
        return (column, rest.offset)
    }

    /// Velocity from recent samples (time, delta), ignoring anything older
    /// than `window` seconds before the last one.
    public static func velocity(_ samples: [(time: Double, delta: Double)], now: Double? = nil, window: Double = 0.08) -> Double {
        guard let last = samples.last else { return 0 }
        // Fingers held still before lifting: no throw.
        if let now, now - last.time > 0.06 { return 0 }
        let recent = samples.filter { last.time - $0.time <= window }
        guard let first = recent.first, recent.count > 1 else { return 0 }
        let span = max(last.time - first.time, 1.0 / 120)
        return recent.dropFirst().reduce(0) { $0 + $1.delta } / span
    }
}

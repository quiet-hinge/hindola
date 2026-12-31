import CoreGraphics
import Foundation

/// One scroll event, reduced to what the gesture logic needs.
public struct ScrollInput {
    /// kCGScrollWheelEventScrollPhase: 1 began, 2 changed, 4 ended,
    /// 8 cancelled, 128 may begin; 0 for a mouse wheel.
    public var phase: Int64
    /// kCGScrollWheelEventMomentumPhase: 1 begin, 2 continue, 3 end.
    public var momentum: Int64
    public var dx: Double
    public var dy: Double
    /// Accessibility coordinates.
    public var point: CGPoint
    /// The scroll modifier keys are held.
    public var held: Bool

    public init(phase: Int64, momentum: Int64 = 0, dx: Double, dy: Double, point: CGPoint, held: Bool = false) {
        self.phase = phase
        self.momentum = momentum
        self.dx = dx
        self.dy = dy
        self.point = point
        self.held = held
    }
}

/// Decides which scroll gestures move the strip. Once a gesture starts
/// somewhere Hindola listens (a title bar, or anywhere with the modifier
/// held) the whole gesture is Hindola's, so apps never see half a gesture.
public struct GestureRecognizer {
    public enum State { case idle, deciding, following, ignoring }
    public private(set) var state = State.idle
    /// After a throw macOS keeps sending momentum; the strip coasts by
    /// itself, so those events are swallowed until macOS says they're over.
    public private(set) var swallowingMomentum = false
    public var titleBarSwipe = true
    private var sideways = true

    static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4, cancelled: Int64 = 8, mayBegin: Int64 = 128
    static let momentumEnded: Int64 = 3

    public init() {}

    /// Events were lost (the event tap was interrupted): start clean.
    public mutating func reset(_ engine: Engine) {
        if state == .following { engine.dragCancelled() }
        state = .idle
        swallowingMomentum = false
    }

    /// Returns true when the event is Hindola's and must not reach the app.
    public mutating func handle(_ e: ScrollInput, _ engine: Engine, log: (String) -> Void = { _ in }) -> Bool {
        if e.momentum != 0 {
            guard swallowingMomentum else { return false }
            if e.momentum == Self.momentumEnded { swallowingMomentum = false }
            return true
        }
        // A mouse wheel: no phases at all.
        if e.phase == 0 {
            guard e.held else { return false }
            engine.wheel(by: -(abs(e.dx) > abs(e.dy) ? e.dx : e.dy) * 4, at: e.point)
            return true
        }
        let finished = e.phase == Self.ended || e.phase == Self.cancelled
        if e.phase == Self.began || e.phase == Self.mayBegin, state == .following || state == .ignoring {
            // A new gesture while the last one never finished (lost events).
            if state == .following { engine.dragCancelled() }
            state = .idle
        }
        switch state {
        case .idle:
            guard e.phase == Self.began || e.phase == Self.mayBegin else { return false }
            let overTitle = titleBarSwipe && engine.isOverTitleBar(e.point)
            log("gesture at \(Int(e.point.x)),\(Int(e.point.y)): title bar \(overTitle), keys held \(e.held)")
            guard e.held || overTitle else { return false }
            swallowingMomentum = false
            state = .deciding
            return decide(e, engine, finished: finished, log: log)
        case .deciding:
            return decide(e, engine, finished: finished, log: log)
        case .following:
            engine.dragMoved(by: -(sideways ? e.dx : e.dy))
            if finished {
                engine.dragEnded()
                swallowingMomentum = e.phase == Self.ended
                state = .idle
            }
            return true
        case .ignoring:
            // A vertical swipe on a title bar: not ours, and nothing for the
            // app either. Let it run out.
            if finished { state = .idle }
            return true
        }
    }

    /// The first moving event decides: sideways (or anything with the
    /// modifier held) moves the strip; otherwise the gesture is ignored.
    private mutating func decide(_ e: ScrollInput, _ engine: Engine, finished: Bool, log: (String) -> Void) -> Bool {
        if finished { state = .idle; return true }
        if e.dx == 0, e.dy == 0 { return true }
        let isSideways = abs(e.dx) > abs(e.dy) * 1.2
        guard e.held || isSideways, engine.dragBegan(at: e.point) else {
            log("not taken: sideways \(isSideways)")
            state = .ignoring
            return true
        }
        sideways = isSideways || !e.held
        log("swipe taken")
        state = .following
        engine.dragMoved(by: -(sideways ? e.dx : e.dy))
        return true
    }
}

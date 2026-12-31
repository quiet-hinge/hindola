import AppKit
import HindolaEngine

/// A thin bar at the bottom of the screen showing where you are on the
/// strip: one segment per column, the visible part lit, the focused column
/// brightest. Appears when the strip scrolls or focus moves, then fades.
final class StripIndicator {
    static let shared = StripIndicator()

    private var window: NSWindow?
    private var hideTask: DispatchWorkItem?
    private var lastShown: [Double] = []

    /// Called whenever the engine changes; shows the bar only if the strip
    /// looks different from last time.
    func update() {
        guard Store.shared.settings.stripIndicator, !Panels.shared.overviewOpen,
              let map = Engine.shared.stripMap() else { hide(animated: false); return }
        let signature = map.columns.flatMap { [$0.x.rounded(), $0.width.rounded()] } + [Double(map.focus), map.viewport.rounded()]
        guard signature != lastShown else { return }
        lastShown = signature
        show(map)
    }

    private func show(_ map: (columns: [(x: Double, width: Double)], viewport: Double, focus: Int, display: CGRect)) {
        let area = Coordinates.toAppKit(map.display)
        let size = CGSize(width: min(200, max(120, area.width * 0.12)), height: 4)
        let rect = CGRect(x: area.midX - size.width / 2, y: area.minY + 8, width: size.width, height: size.height)
        let w = window ?? makeWindow(rect)
        window = w
        let view = w.contentView as? StripBarView
        view?.columns = map.columns
        view?.viewport = map.viewport
        view?.focus = map.focus
        w.setFrame(rect, display: true)
        // A zero-length animation also cancels a fade still running.
        NSAnimationContext.runAnimationGroup { $0.duration = 0; w.animator().alphaValue = 1 }
        w.orderFront(nil)
        hideTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.hide(animated: true) }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: task)
    }

    private func makeWindow(_ rect: CGRect) -> NSWindow {
        let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.level = .floating
        // Transient, like the focus border: hidden during Mission Control.
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        w.contentView = StripBarView()
        return w
    }

    private func hide(animated: Bool) {
        hideTask?.cancel()
        hideTask = nil
        if !animated { lastShown = [] }
        guard let w = window, w.isVisible else { return }
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; w.animator().alphaValue = 0 },
                                                 completionHandler: { [weak w] in if w?.alphaValue == 0 { w?.orderOut(nil) } })
        } else {
            w.orderOut(nil)
        }
    }
}

final class StripBarView: NSView {
    var columns: [(x: Double, width: Double)] = [] { didSet { needsDisplay = true } }
    var viewport: Double = 1
    var focus = 0

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let first = columns.map(\.x).min(), let last = columns.map({ $0.x + $0.width }).max() else { return }
        let lo = min(first, 0), hi = max(last, viewport)
        let scale = bounds.width / max(hi - lo, 1)
        let r = bounds.height / 2
        NSColor.black.withAlphaComponent(0.35).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        for (i, c) in columns.enumerated() {
            let seg = CGRect(x: (c.x - lo) * scale, y: 0, width: max(c.width * scale - 1, 1), height: bounds.height)
            let visible = c.x < viewport && c.x + c.width > 0
            let alpha: CGFloat = i == focus ? 1 : (visible ? 0.6 : 0.25)
            NSColor.white.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: seg, xRadius: r, yRadius: r).fill()
        }
    }
}

/// While a window is dragged along the strip: a thin line where it will land
/// (or an outline around the column it will stack onto). Escape calls the
/// drop off. Public API only: a click-through panel and a key monitor.
final class DropMarkerPanel {
    static let shared = DropMarkerPanel()

    private var window: NSWindow?
    private var monitor: Any?

    func update(_ marker: CGRect?) {
        guard let marker else { hide(); return }
        let rect = Coordinates.toAppKit(marker)
        let w = window ?? makeWindow(rect)
        window = w
        (w.contentView as? DropMarkerView)?.outline = marker.width > 12
        w.setFrame(rect, display: true)
        w.orderFront(nil)
        if monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == 53 { Engine.shared.cancelWindowDrag() }
            }
        }
    }

    private func hide() {
        window?.orderOut(nil)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func makeWindow(_ rect: CGRect) -> NSWindow {
        let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        w.contentView = DropMarkerView()
        return w
    }
}

final class DropMarkerView: NSView {
    var outline = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setFill()
        NSColor.controlAccentColor.setStroke()
        if outline {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 10, yRadius: 10)
            path.lineWidth = 3
            path.stroke()
        } else {
            NSBezierPath(roundedRect: bounds, xRadius: bounds.width / 2, yRadius: bounds.width / 2).fill()
        }
    }
}

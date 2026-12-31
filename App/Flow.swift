import AppKit
import HindolaCore
import HindolaEngine
import ScreenCaptureKit
import SwiftUI

/// The overview as a Cover Flow carousel: the strip's columns as cards,
/// thrown with the trackpad or stepped with the arrow keys.
final class OverviewModel: ObservableObject {
    @Published var columns: [Engine.OverviewColumn]
    /// Fractional card position under the centre; animates between cards.
    @Published var position: Double
    @Published var previews: [WindowID: NSImage] = [:]
    let display: String
    /// The column that had focus when the overview opened.
    let focus: Int
    private var samples: [(time: Double, delta: Double)] = []
    private var previewTask: Task<Void, Never>?

    func cancelPreviews() {
        previewTask?.cancel()
        previewTask = nil
    }

    init() {
        let snapshot = Engine.shared.overviewColumns()
        columns = snapshot.columns
        position = Double(snapshot.focus)
        display = snapshot.display
        focus = snapshot.focus
    }

    var selected: Int { min(max(Int(position.rounded()), 0), max(columns.count - 1, 0)) }

    func select(_ index: Int) {
        let target = min(max(index, 0), columns.count - 1)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { position = Double(target) }
    }

    func move(_ delta: Int) {
        let from = selected
        let to = Engine.shared.overviewMove(column: from, by: delta)
        columns = Engine.shared.overviewColumns().columns
        position = Double(from)
        select(to)
    }

    /// Two-finger swipes slide the cards; on release they coast and settle
    /// on the nearest one, like the strip itself.
    func scroll(_ event: NSEvent) {
        if event.momentumPhase != [] { return }   // our own coast replaces macOS's
        let delta = -(abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY)
        let cards = Double(delta) / (event.hasPreciseScrollingDeltas ? 220 : 2)
        if event.phase == .ended || event.phase == .cancelled {
            let velocity = Motion.velocity(samples, now: ProcessInfo.processInfo.systemUptime)
            samples = []
            select(Int((position + velocity * Store.shared.settings.coast).rounded()))
            return
        }
        samples.append((ProcessInfo.processInfo.systemUptime, cards))
        position = min(max(position + cards, -0.4), Double(columns.count - 1) + 0.4)
        if !event.hasPreciseScrollingDeltas { select(selected) }
    }

    /// Live previews through ScreenCaptureKit. Needs Screen Recording; the
    /// images stay in memory while the overview is open.
    func loadPreviews() {
        guard #available(macOS 14.0, *), CGPreflightScreenCaptureAccess() else { return }
        let entries = columns.flatMap(\.entries)
        previewTask = Task { @MainActor [weak self] in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
            for entry in entries {
                guard let self, !Task.isCancelled else { return }
                guard let window = Self.match(entry, in: content.windows) else { continue }
                let filter = SCContentFilter(desktopIndependentWindow: window)
                // Ask for the pixels the window really has, not an assumed 2x:
                // on a 1x display a bigger request leaves the content small in
                // one corner of a blank image.
                let info = SCShareableContent.info(for: filter)
                let size = info.contentRect.isEmpty ? window.frame : info.contentRect
                let pixels = max(1, CGFloat(info.pointPixelScale))
                let shrink = min(1, 1280 / max(size.width * pixels, 1))
                let config = SCStreamConfiguration()
                config.width = max(1, min(4096, Int((size.width * pixels * shrink).rounded())))
                config.height = max(1, min(4096, Int((size.height * pixels * shrink).rounded())))
                config.scalesToFit = true
                config.showsCursor = false
                if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                    previews[entry.id] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                }
            }
        }
    }

    private static func match(_ entry: Engine.OverviewColumn.Entry, in windows: [SCWindow]) -> SCWindow? {
        let mine = windows.filter { $0.owningApplication?.processID == entry.pid && $0.windowLayer == 0 }
        if let frame = entry.frame,
           let hit = mine.first(where: { abs($0.frame.minX - frame.minX) < 4 && abs($0.frame.minY - frame.minY) < 4 }) {
            return hit
        }
        return mine.first { $0.title == entry.title } ?? (mine.count == 1 ? mine.first : nil)
    }
}

struct FlowView: View {
    @ObservedObject var model: OverviewModel
    let close: (Int?) -> Void

    var body: some View {
        GeometryReader { geo in
            let cardHeight = min(420, geo.size.height * 0.48)
            let cardWidth = cardHeight * 0.78
            ZStack {
                Rectangle().fill(.black.opacity(0.62)).onTapGesture { close(nil) }
                VStack(spacing: 22) {
                    Text(model.display).font(.headline).foregroundStyle(.white.opacity(0.75))
                    ZStack {
                        ForEach(model.columns) { column in
                            let d = Double(column.id) - model.position
                            card(column, width: cardWidth, height: cardHeight)
                                .rotation3DEffect(.degrees(max(-62, min(62, -d * 62))), axis: (0, 1, 0), perspective: 0.55)
                                .scaleEffect(1 - min(abs(d), 1.5) * 0.14)
                                .offset(x: offsetX(d, width: cardWidth))
                                .opacity(abs(d) > 5 ? 0 : 1)
                                .zIndex(-abs(d))
                                .onTapGesture { abs(d) < 0.5 ? close(column.id) : model.select(column.id) }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(spokenLabel(column))
                                .accessibilityAddTraits(column.id == model.selected ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction { close(column.id) }
                        }
                    }
                    .frame(height: cardHeight + 40)
                    titleLine
                    Text("swipe or ←/→ to browse   ⇧←/⇧→ reorder   1-9 jump   ↩ go   esc close")
                        .font(.callout.monospaced()).foregroundStyle(.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The centre card sits in the middle; the rest fan out close together.
    private func offsetX(_ d: Double, width: Double) -> Double {
        let near = max(-1, min(1, d)) * width * 0.78
        let far = (d - max(-1, min(1, d))) * width * 0.26
        return near + far
    }

    @ViewBuilder
    private var titleLine: some View {
        if model.columns.indices.contains(model.selected),
           let entry = model.columns[model.selected].entries.first(where: \.active) ?? model.columns[model.selected].entries.first {
            VStack(spacing: 4) {
                Text(appName(entry.pid)).font(.title3.bold()).foregroundStyle(.white)
                Text(entry.title).font(.callout).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            .frame(maxWidth: 600)
        }
    }

    /// "Safari, Inbox, column 2 of 5, focused": what VoiceOver reads for a card.
    private func spokenLabel(_ column: Engine.OverviewColumn) -> String {
        let entries = column.tabbed ? column.entries.filter(\.active) : column.entries
        var parts = entries.map { entry in
            [appName(entry.pid), entry.title].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        if column.tabbed { parts.append("\(column.entries.count) tabs") }
        parts.append("column \(column.id + 1) of \(model.columns.count)")
        if column.id == model.focus { parts.append("focused") }
        return parts.joined(separator: ", ")
    }

    private func appName(_ pid: pid_t) -> String {
        NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
    }

    private func card(_ column: Engine.OverviewColumn, width: Double, height: Double) -> some View {
        let entries = column.tabbed ? column.entries.filter(\.active) : column.entries
        return VStack(spacing: 6) {
            ForEach(entries) { entry in
                ZStack {
                    if let image = model.previews[entry.id] {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).clipped()
                    } else {
                        VStack(spacing: 8) {
                            if let icon = NSRunningApplication(processIdentifier: entry.pid)?.icon {
                                Image(nsImage: icon).resizable().frame(width: 64, height: 64)
                            }
                            Text(appName(entry.pid)).font(.headline).lineLimit(1)
                            Text(entry.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                .multilineTextAlignment(.center).padding(.horizontal, 8)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .frame(width: width, height: height)
        .overlay(alignment: .trailing) {
            if column.linked {
                Image(systemName: "link").font(.title2.bold()).foregroundStyle(.white)
                    .padding(8).background(Circle().fill(Color.accentColor)).offset(x: 22)
            }
        }
        .overlay(alignment: .bottom) {
            if column.tabbed {
                Text("\(column.entries.count) tabs").font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(.black.opacity(0.6))).padding(8)
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 18, y: 10)
    }
}

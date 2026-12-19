import SwiftUI
import BridgeCore

/// The displays drawn to physical scale with the alignment guides on them, at the top
/// of the 跨屏 pane. Straight lines across a seam mean the pointer lands level; bent
/// ones show how far off macOS's point-for-point crossing is. A drawn pointer can be
/// dragged about the displays: it shows where it would land leaving the display it is
/// on, and dragged over a seam it lands there, as the real one would.
///
/// Everything drawn comes from BridgeCore (`CrossingDiagram`, `pointerPreview`), the
/// same code the engine and the on-screen guides use.
struct CrossingDiagramView: View {
    let diagram: CrossingDiagram
    let router: ScreenRouter
    let main: String
    let displays: [Display]
    let corrected: Bool
    /// ScreenBridge is paused: the picture previews the settings; the real pointer
    /// still follows the system arrangement.
    let preview: Bool
    /// The seam whose offset row the pointer is over.
    let highlighted: String?
    /// The demonstration pointer once it has been moved; nil until then (the "drag me"
    /// hint shows), and ignored when its display is gone or was rearranged.
    @State private var walked: DiagramPointer?
    /// Where the drag was at its last step: the pointer is moved by the difference, so
    /// it can stop at an edge or land elsewhere while the hand keeps going.
    @State private var lastDrag: CGPoint?
    /// Keyboard focus is on the demonstration pointer (arrow keys move it).
    @FocusState private var focused: Bool
    /// The real pointer is hidden while it drags the drawn one, so only one arrow shows.
    @State private var dragging = false
    /// True while the button is down on the picture. SwiftUI resets it when the gesture
    /// ends and also when it is cancelled, which `onEnded` never reports.
    @GestureState private var pressed = false
    /// Where the press began whose drag was cut short (window closed, another app came
    /// forward, the displays changed under it). The button can still be down and the
    /// gesture still reporting: the rest of that press moves nothing.
    @State private var interrupted: CGPoint?
    @State private var dragStart = CGPoint.zero

    private static let height: CGFloat = 290
    private static let labelSpace: CGFloat = 30
    private static let inset: CGFloat = 12
    /// Points per millimeter at most, so one small display does not fill the pane.
    private static let maximumScale: CGFloat = 1.2

    private struct Layout {
        let scale: CGFloat
        let origin: CGPoint
        let bounds: CGRect
        func point(_ mm: CGPoint) -> CGPoint {
            CGPoint(x: origin.x + (mm.x - bounds.minX) * scale, y: origin.y + (mm.y - bounds.minY) * scale)
        }
        func rect(_ mm: CGRect) -> CGRect {
            CGRect(origin: point(mm.origin), size: CGSize(width: mm.width * scale, height: mm.height * scale))
        }
    }
    private func layout(in size: CGSize) -> Layout? {
        let bounds = diagram.bounds
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0, bounds.width.isFinite, bounds.height.isFinite else { return nil }
        let width = size.width - Self.inset * 2, height = size.height - Self.inset * 2 - Self.labelSpace
        let scale = min(width / bounds.width, height / bounds.height, Self.maximumScale)
        return Layout(scale: scale,
                      origin: CGPoint(x: (size.width - bounds.width * scale) / 2,
                                      y: Self.inset + (height - bounds.height * scale) / 2),
                      bounds: bounds)
    }

    private var mainScreen: CrossingDiagram.Screen? { diagram.screens.first { $0.id == main } }
    /// Starts on the main display, between two guide lines so it does not sit on one.
    private var pointer: DiagramPointer {
        if let walked, usable(walked) { return walked }
        let bounds = mainScreen?.bounds ?? .zero
        return DiagramPointer(screen: main, point: CGPoint(x: bounds.minX + 0.5 * max(bounds.width - 1, 0),
                                                           y: bounds.minY + 0.25 * max(bounds.height - 1, 0)))
    }
    private var pointerScreen: CrossingDiagram.Screen? { diagram.screens.first { $0.id == pointer.screen } }
    /// Still on a display that is there, where it was, and that the pointer can leave
    /// again: the main display, or one that shares an edge with another.
    private func usable(_ pointer: DiagramPointer) -> Bool {
        diagram.screens.contains { $0.id == pointer.screen && $0.bounds.contains(pointer.point) }
            && (pointer.screen == main || diagram.seams.contains { $0.first == pointer.screen || $0.second == pointer.screen })
    }
    private func name(_ id: String) -> String { displays.first { $0.id == id }?.name ?? "显示器" }
    private func deviationText(_ value: Double, vertical: Bool) -> String {
        guard abs(value) >= 0.05 else { return "0 mm" }
        let amount = abs(value).formatted(.number.precision(.fractionLength(1)))
        return "\(vertical ? (value > 0 ? "右" : "左") : (value > 0 ? "低" : "高")) \(amount) mm"
    }

    /// Where the demonstration pointer lands through each edge of its display that has a neighbor.
    private var previews: [(edge: ScreenEdge, preview: PointerPreview)] {
        let pointer = pointer
        return [ScreenEdge.left, .right, .top, .bottom].compactMap { edge in
            let tangent = edge == .left || edge == .right ? pointer.point.y : pointer.point.x
            let preview = router.pointerPreview(from: pointer.screen, at: tangent, toward: edge, in: diagram)
            return preview == .noNeighbor ? nil : (edge, preview)
        }
    }
    private func edgeName(_ edge: ScreenEdge) -> String {
        switch edge { case .left: "往左"; case .right: "往右"; case .top: "往上"; case .bottom: "往下" }
    }
    /// What cannot be drawn as a landing, in words under the picture.
    private var notes: [String] {
        previews.compactMap { edge, preview in
            switch preview {
            // Only leaving the main display takes the push.
            case .nearestEnd: pointer.screen == main ? "\(edgeName(edge))：超出邻屏范围，多推一下后从空心点进入。"
                                                     : "\(edgeName(edge))：超出邻屏范围，从空心点进入。"
            case .leftToSystem: "\(edgeName(edge))：超出邻屏范围，由 macOS 决定是过去还是停在边缘。"
            default: nil
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                Canvas { context, size in
                    guard let layout = layout(in: size) else { return }
                    draw(in: &context, layout: layout)
                }
                .contentShape(Rectangle())
                .allowsHitTesting(!diagram.seams.isEmpty)
                // The drag is mapped back through the layout the drawing uses.
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($pressed) { _, state, _ in state = true }
                    .onChanged { value in
                        if let cut = interrupted {
                            if cut == value.startLocation { return }
                            interrupted = nil      // a new press
                        }
                        if !dragging {
                            guard !diagram.seams.isEmpty else { return }
                            dragging = true
                            NSCursor.hide()
                            // A press on a display puts the pointer there; from there it is walked.
                            dragStart = value.startLocation
                            place(at: value.startLocation, in: proxy.size)
                            lastDrag = value.startLocation
                        }
                        let from = lastDrag ?? value.location
                        walk(by: CGSize(width: value.location.x - from.x, height: value.location.y - from.y), in: proxy.size)
                        lastDrag = value.location
                    }
                    .onEnded { _ in endPress() })
            }
            .frame(height: Self.height)
            // A display alone has no seam: nothing is corrected and there is no reference point.
            .overlay(alignment: .bottomLeading) {
                if !diagram.seams.isEmpty { Text("● 基准点").font(.caption2).foregroundStyle(.secondary) }
            }
            .overlay(alignment: .topLeading) {
                if !diagram.seams.isEmpty {
                    Text(preview ? "仅预览" : corrected ? "已校正" : "未校正")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(preview ? Color.secondary.opacity(0.2)
                                                   : corrected ? Color.green.opacity(0.2) : Color.orange.opacity(0.2)))
                }
            }
            .onDisappear { endDrag() }
            // A drag can stop without ending: the window closed under it (the pane
            // outlives its window), another app came forward, the last neighbor was
            // unplugged. Each must give the real pointer back.
            .onChange(of: pressed) { down in if !down { endPress() } }
            // A titled window: the settings window, not a popover closing on the very click that starts a drag.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                if (note.object as? NSWindow)?.styleMask.contains(.titled) == true { interrupt() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in interrupt() }
            // Displays plugged, unplugged or rearranged: a pointer left on a display
            // that is gone or cut off goes back to the start, for good. A drag goes on
            // only if its pointer is still drawn where it was.
            .onChange(of: diagram.screens) { _ in
                let lost = walked.map { !usable($0) } ?? false
                if lost { walked = nil }
                if lost || diagram.seams.isEmpty { interrupt() } else { walked?.rest() }
            }
            .modifier(PointerKeys(focused: $focused, enabled: !diagram.seams.isEmpty) { dx, dy in nudge(dx, dy) })
            .accessibilityElement()
            .accessibilityHidden(diagram.seams.isEmpty)
            .accessibilityLabel("演示指针")
            .accessibilityValue(accessibilityValue)
            .accessibilityAction(named: "往上移") { nudge(0, -0.05) }
            .accessibilityAction(named: "往下移") { nudge(0, 0.05) }
            .accessibilityAction(named: "往左移") { nudge(-0.05, 0) }
            .accessibilityAction(named: "往右移") { nudge(0.05, 0) }
            ForEach(notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var accessibilityParts: [String] {
        ["在\(name(pointer.screen))上"] + previews.map { edge, preview in
            switch preview {
            case .lands(let screen, _, let deviation):
                "\(edgeName(edge))落在\(name(screen))，\(deviationText(deviation, vertical: edge == .top || edge == .bottom))"
            case .nearestEnd(let screen, _): "\(edgeName(edge))从\(name(screen))最近一端进入"
            default: "\(edgeName(edge))交给系统"
            }
        }
    }
    private var accessibilityValue: String { accessibilityParts.joined(separator: "；")
    }

    /// Hiding is counted by AppKit: exactly one unhide per hide, also if the view goes
    /// away mid-drag.
    private func endDrag() {
        lastDrag = nil
        walked?.rest()
        if dragging { dragging = false; NSCursor.unhide() }
    }
    /// The button came up, or the gesture was cancelled.
    private func endPress() {
        endDrag()
        interrupted = nil
    }
    /// Something took the drag away while the button may still be down.
    private func interrupt() {
        guard dragging else { return }
        interrupted = dragStart
        endDrag()
    }
    /// Moves the pointer by fractions of the display it is on.
    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let bounds = pointerScreen?.bounds else { return }
        walked = router.step(pointer, by: CGPoint(x: dx * bounds.width, y: dy * bounds.height), main: main, in: diagram)
    }
    /// Puts the pointer at a spot in the picture, when that spot is on a display.
    private func place(at location: CGPoint, in size: CGSize) {
        guard let layout = layout(in: size) else { return }
        for screen in diagram.screens {
            let frame = layout.rect(screen.frame)
            guard frame.width > 0, frame.height > 0, frame.contains(location) else { continue }
            let bounds = screen.bounds
            walked = DiagramPointer(screen: screen.id, point: CGPoint(
                x: bounds.minX + (location.x - frame.minX) / frame.width * max(bounds.width - 1, 0),
                y: bounds.minY + (location.y - frame.minY) / frame.height * max(bounds.height - 1, 0)))
            return
        }
    }
    /// Moves the pointer by a distance in the picture, at the scale of the display it is on.
    private func walk(by distance: CGSize, in size: CGSize) {
        guard let layout = layout(in: size), let screen = pointerScreen else { return }
        let frame = layout.rect(screen.frame)
        guard frame.width > 0, frame.height > 0, distance != .zero else { return }
        walked = router.step(pointer, by: CGPoint(x: distance.width / frame.width * screen.bounds.width,
                                                  y: distance.height / frame.height * screen.bounds.height),
                             main: main, in: diagram)
    }

    private func draw(in context: inout GraphicsContext, layout: Layout) {
        let frames = Dictionary(uniqueKeysWithValues: diagram.screens.map { ($0.id, layout.rect($0.frame)) })
        let lit: Set<String> = Set(diagram.seams.filter { $0.id == highlighted }.flatMap { [$0.first, $0.second] })
        func text(_ string: String, color: Color, size: CGFloat = 10, weight: Font.Weight = .regular) -> Text {
            Text(string).font(.system(size: size, weight: weight)).foregroundColor(color)
        }
        // Screens.
        for screen in diagram.screens {
            guard let frame = frames[screen.id] else { continue }
            let shape = Path(roundedRect: frame, cornerRadius: 5)
            context.fill(shape, with: .color(.primary.opacity(0.06)))
            context.stroke(shape, with: .color(lit.contains(screen.id) ? .accentColor : .secondary.opacity(0.7)),
                           lineWidth: lit.contains(screen.id) ? 2.5 : 1)
            // Name and size on two lines, the name shortened to its display's width so
            // it never runs into the neighbor.
            var label = name(screen.id)
            let room = max(frame.width + 12, 60)
            while label.count > 4, context.resolve(text(label, color: .secondary)).measure(in: CGSize(width: 1000, height: 40)).width > room {
                label = String(label.dropLast(2).trimmingCharacters(in: .whitespaces)) + "…"
            }
            context.draw(text(label, color: .secondary), at: CGPoint(x: frame.midX, y: frame.maxY + 9), anchor: .center)
            let size = "\(Int(screen.frame.width.rounded()))×\(Int(screen.frame.height.rounded())) mm"
            context.draw(text(size, color: .secondary), at: CGPoint(x: frame.midX, y: frame.maxY + 21), anchor: .center)
        }
        let conflicting = Set(diagram.seams.filter(\.conflicting).map(\.id))
        // Guide lines, their connectors across each seam, and how far off level they land.
        for line in diagram.lines {
            guard let frame = frames[line.screen], let screen = diagram.screens.first(where: { $0.id == line.screen }) else { continue }
            let color = AlignmentGuides.colors[line.index % AlignmentGuides.colors.count]
            var layer = context
            layer.opacity = line.secondary ? 0.55 : 1
            let at = line.vertical
                ? frame.minX + (line.position - screen.frame.minX) * layout.scale
                : frame.minY + (line.position - screen.frame.minY) * layout.scale
            var path = Path()
            if line.vertical {
                path.move(to: CGPoint(x: at, y: frame.minY)); path.addLine(to: CGPoint(x: at, y: frame.maxY))
            } else {
                path.move(to: CGPoint(x: frame.minX, y: at)); path.addLine(to: CGPoint(x: frame.maxX, y: at))
            }
            layer.stroke(path, with: .color(color), lineWidth: 1.5)
            guard let seam = line.seam else {
                // Where the line starts: its number.
                let label = line.vertical ? CGPoint(x: at + 6, y: frame.midY) : CGPoint(x: frame.midX, y: at - 6)
                layer.draw(text("\(line.index + 1)", color: color, weight: .bold), at: label, anchor: .center)
                continue
            }
            guard let from = diagram.lines.first(where: {
                $0.screen == line.source && $0.index == line.index && $0.group == line.group && $0.vertical == line.vertical
            }), let sourceFrame = frames[line.source],
                  let sourceScreen = diagram.screens.first(where: { $0.id == line.source }) else { continue }
            let fromAt = line.vertical
                ? sourceFrame.minX + (from.position - sourceScreen.frame.minX) * layout.scale
                : sourceFrame.minY + (from.position - sourceScreen.frame.minY) * layout.scale
            // Which side of the seam this display is on comes from the seam itself (its
            // second display is the right or lower one), not from where the boxes ended
            // up: in a loop that does not close, two boxes can overlap.
            let after = diagram.seams.first { $0.id == seam }?.second == line.screen
            var connector = Path()
            if line.vertical {
                connector.move(to: CGPoint(x: fromAt, y: after ? sourceFrame.maxY : sourceFrame.minY))
                connector.addLine(to: CGPoint(x: at, y: after ? frame.minY : frame.maxY))
            } else {
                connector.move(to: CGPoint(x: after ? sourceFrame.maxX : sourceFrame.minX, y: fromAt))
                connector.addLine(to: CGPoint(x: after ? frame.minX : frame.maxX, y: at))
            }
            layer.stroke(connector, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            guard !conflicting.contains(seam), abs(line.deviation) >= 0.05 else { continue }
            let label = line.vertical
                ? CGPoint(x: at + 4, y: after ? frame.maxY - 8 : frame.minY + 8)
                : CGPoint(x: after ? frame.maxX - 4 : frame.minX + 4, y: at - 6)
            layer.draw(text(deviationText(line.deviation, vertical: line.vertical), color: color),
                       at: label, anchor: line.vertical ? .leading : (after ? .trailing : .leading))
        }
        // Base points, and a seam that disagrees with the rest of a loop.
        for seam in diagram.seams {
            for anchor in [seam.anchorFirst, seam.anchorSecond] {
                let center = layout.point(anchor)
                context.fill(Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)), with: .color(.primary))
            }
            if seam.conflicting {
                let a = layout.point(seam.anchorFirst), b = layout.point(seam.anchorSecond)
                context.draw(text("这条缝的校准与其他缝不一致", color: .orange, weight: .semibold),
                             at: CGPoint(x: (a.x + b.x) / 2, y: min(a.y, b.y) - 10), anchor: .center)
            }
        }
        // The demonstration pointer and where it lands. A display alone has nowhere to land.
        let pointer = pointer
        guard !diagram.seams.isEmpty, let frame = frames[pointer.screen], let bounds = pointerScreen?.bounds,
              bounds.width > 0, bounds.height > 0 else { return }
        let here = CGPoint(x: frame.minX + (pointer.point.x - bounds.minX) / bounds.width * frame.width,
                           y: frame.minY + (pointer.point.y - bounds.minY) / bounds.height * frame.height)
        for (edge, preview) in previews {
            let exit: CGPoint
            switch edge {
            case .left: exit = CGPoint(x: frame.minX, y: here.y)
            case .right: exit = CGPoint(x: frame.maxX, y: here.y)
            case .top: exit = CGPoint(x: here.x, y: frame.minY)
            case .bottom: exit = CGPoint(x: here.x, y: frame.maxY)
            }
            var path = Path()
            path.move(to: here); path.addLine(to: exit)
            let stroke = StrokeStyle(lineWidth: 1, dash: [2, 3])
            /// The landing is drawn a little inside the neighbor, clear of the seam and
            /// the base point on it; the path enters at the true height first.
            func inside(_ entry: CGPoint) -> CGPoint {
                let depth: CGFloat = 16
                switch edge {
                case .left: return CGPoint(x: entry.x - depth, y: entry.y)
                case .right: return CGPoint(x: entry.x + depth, y: entry.y)
                case .top: return CGPoint(x: entry.x, y: entry.y - depth)
                case .bottom: return CGPoint(x: entry.x, y: entry.y + depth)
                }
            }
            switch preview {
            case .lands(_, let target, let deviation):
                let entry = layout.point(target), landing = inside(entry)
                path.addLine(to: entry); path.addLine(to: landing)
                context.stroke(path, with: .color(.accentColor), style: stroke)
                context.fill(Path(ellipseIn: CGRect(x: landing.x - 4, y: landing.y - 4, width: 8, height: 8)), with: .color(.accentColor))
                // Level needs no number, as on the guide lines: with correction on it
                // would read "0 mm" wherever the pointer is.
                guard abs(deviation) >= 0.05 else { break }
                let vertical = edge == .top || edge == .bottom
                // On a plate, so it stays readable over the guide labels around it.
                let label = context.resolve(text(deviationText(deviation, vertical: vertical), color: .white, weight: .semibold))
                let extent = label.measure(in: CGSize(width: 200, height: 40))
                let plate = CGRect(x: landing.x - extent.width / 2 - 5, y: landing.y + 7, width: extent.width + 10, height: extent.height + 4)
                context.fill(Path(roundedRect: plate, cornerRadius: 4), with: .color(.accentColor))
                context.draw(label, at: CGPoint(x: plate.midX, y: plate.midY), anchor: .center)
            case .nearestEnd(_, let target):
                let entry = layout.point(target), landing = inside(entry)
                path.addLine(to: entry); path.addLine(to: landing)
                context.stroke(path, with: .color(.primary.opacity(0.45)), style: stroke)
                context.stroke(Path(ellipseIn: CGRect(x: landing.x - 4, y: landing.y - 4, width: 8, height: 8)),
                               with: .color(.accentColor), lineWidth: 1.5)
            case .leftToSystem:
                context.stroke(path, with: .color(.primary.opacity(0.45)), style: stroke)
                var bar = Path()
                if edge == .left || edge == .right {
                    bar.move(to: CGPoint(x: exit.x, y: exit.y - 5)); bar.addLine(to: CGPoint(x: exit.x, y: exit.y + 5))
                } else {
                    bar.move(to: CGPoint(x: exit.x - 5, y: exit.y)); bar.addLine(to: CGPoint(x: exit.x + 5, y: exit.y))
                }
                context.stroke(bar, with: .color(.primary), lineWidth: 2)
            case .noNeighbor:
                break
            }
        }
        // The demonstration pointer looks like the real one: an arrow with its tip at
        // the spot, and a hint until it has been dragged.
        var arrow = Path()
        for (index, corner) in [(0.0, 0.0), (0, 16), (4.2, 12.2), (7.2, 18.6), (9.8, 17.4), (6.9, 11.2), (12, 11.2)].enumerated() {
            let point = CGPoint(x: here.x + corner.0, y: here.y + corner.1)
            if index == 0 { arrow.move(to: point) } else { arrow.addLine(to: point) }
        }
        arrow.closeSubpath()
        if focused {
            context.stroke(Path(ellipseIn: CGRect(x: here.x - 9, y: here.y - 6, width: 30, height: 30)),
                           with: .color(.accentColor), lineWidth: 2)
        }
        context.stroke(arrow, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        context.fill(arrow, with: .color(.black))
        if walked == nil {
            let hint = context.resolve(text("拖动我", color: .white, weight: .semibold))
            let extent = hint.measure(in: CGSize(width: 200, height: 40))
            let plate = CGRect(x: here.x + 16, y: here.y + 6, width: extent.width + 10, height: extent.height + 4)
            context.fill(Path(roundedRect: plate, cornerRadius: 4), with: .color(.accentColor))
            context.draw(hint, at: CGPoint(x: plate.midX, y: plate.midY), anchor: .center)
        }
    }
}

/// Arrow keys move the demonstration pointer 1% of its display at a time while it has keyboard focus.
/// The ring is drawn around the pointer itself; the system's would surround the whole
/// picture. Before macOS 14 that ring cannot be turned off, so the picture stays out of
/// the key loop there and VoiceOver's actions move the pointer.
private struct PointerKeys: ViewModifier {
    var focused: FocusState<Bool>.Binding
    /// A display alone draws no pointer: nothing to focus or move.
    let enabled: Bool
    let nudge: (CGFloat, CGFloat) -> Void
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusable(enabled).focused(focused).focusEffectDisabled()
                .onMoveCommand { direction in
                    switch direction {
                    case .up: nudge(0, -0.01)
                    case .down: nudge(0, 0.01)
                    case .left: nudge(-0.01, 0)
                    case .right: nudge(0.01, 0)
                    default: break
                    }
                }
        } else {
            content
        }
    }
}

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
                    guard let layout = DiagramLayout(diagram, in: size) else { return }
                    var painter = DiagramPainter(diagram: diagram, layout: layout,
                                                 names: Dictionary(displays.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
                                                 highlighted: highlighted)
                    // A display alone has nowhere to land: no pointer.
                    if !diagram.seams.isEmpty { painter.pointer = (pointer, previews, focused, walked == nil) }
                    painter.draw(in: &context)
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
            .frame(height: DiagramLayout.height)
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
                "\(edgeName(edge))落在\(name(screen))，\(DiagramPainter.deviationText(deviation, vertical: edge == .top || edge == .bottom))"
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
        guard let layout = DiagramLayout(diagram, in: size) else { return }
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
        guard let layout = DiagramLayout(diagram, in: size), let screen = pointerScreen else { return }
        let frame = layout.rect(screen.frame)
        guard frame.width > 0, frame.height > 0, distance != .zero else { return }
        walked = router.step(pointer, by: CGPoint(x: distance.width / frame.width * screen.bounds.width,
                                                  y: distance.height / frame.height * screen.bounds.height),
                             main: main, in: diagram)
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

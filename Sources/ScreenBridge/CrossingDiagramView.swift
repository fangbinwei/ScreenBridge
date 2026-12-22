import SwiftUI
import BridgeCore

/// The displays drawn to physical scale with the alignment guides on them, at the top
/// of the 跨屏 pane. Straight lines across a seam mean the pointer lands level; bent
/// ones show how far off macOS's point-for-point crossing is. A drawn pointer can be
/// dragged about the displays: it shows where it would land leaving the display it is
/// on, and dragged over a seam it lands there, as the real one would.
///
/// A neighbor display can be dragged along its seam to where it sits on the desk: the
/// picture shows the move while it lasts (`candidate`, `previewDiagram`), and letting
/// go makes it. A press on the pointer drags the pointer; elsewhere on a display that
/// can be dragged, the display.
///
/// Everything drawn comes from BridgeCore (`CrossingDiagram`, `pointerPreview`,
/// `ArrangementPlan`), the same code the engine and the on-screen guides use.
struct CrossingDiagramView<Editor: View>: View {
    let diagram: CrossingDiagram
    let router: ScreenRouter
    let main: String
    let displays: [Display]
    let corrected: Bool
    /// ScreenBridge is paused: the picture previews the settings; the real pointer
    /// still follows the system arrangement.
    let paused: Bool
    /// The seam whose offset row the pointer is over.
    let highlighted: String?
    /// By display id: how it can be dragged, or why not.
    let drags: [String: Result<ArrangementDrag, ArrangementRefusal>]
    /// The move being shown: dragged or stepped, or settling in the system.
    let candidate: ArrangementPlan?
    /// The arrangement as the candidate would leave it. Drawn in the real diagram's
    /// layout, so nothing rescales under the hand.
    let previewDiagram: CrossingDiagram?
    /// A write is settling: the picture takes no input.
    let busy: Bool
    /// These displays have not been arranged yet: the ones that can be dragged say so.
    let hinting: Bool
    let onPreview: (ArrangementPlan?) -> Void
    let onApply: (ArrangementPlan) -> Void
    let onCancel: () -> Void
    /// Makes a step that is still waiting to be committed. True: there was one.
    let onCommitStep: () -> Bool
    /// One arrow key or VoiceOver adjustment, in millimeters along the display's seam.
    let onStep: (ArrangementDrag, Double) -> Void
    let position: (ArrangementDrag) -> Double
    /// Shown after pressing a display, independent of which one has the keyboard.
    let editor: (ArrangementDrag) -> Editor
    @State private var revealed: Set<String> = []
    /// A step moves the screen, never the button under the pointer.
    @State private var pinnedEditor: (link: String, center: CGPoint)?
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
    /// A display being dragged, as it was at the press: the seam it slides along, the
    /// picture's points per millimeter, where the press was and where the display was.
    private struct DisplayMove {
        let id = UUID()
        let drag: ArrangementDrag
        let scale: CGFloat
        let start: CGPoint
        let from: Double
        /// The move last shown; nil until the pointer has gone 2 points.
        var plan: ArrangementPlan?
    }
    @State private var moving: DisplayMove?
    /// Listens for ESC while a display is dragged.
    @State private var escapeMonitor: Any?
    /// The display the arrow keys move (macOS 14 and later): clicked, not dragged.
    @State private var selected: String?
    /// The hand this view has put on the cursor stack.
    private enum Hand { case none, open, closed }
    @State private var hand = Hand.none
    /// Where the real pointer is over the picture, and how large the picture is.
    @State private var hover: CGPoint?
    @State private var pictureSize = CGSize.zero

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
    private func name(_ id: String) -> String { displays.first { $0.id == id }?.name ?? tr("display.name") }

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
        switch edge { case .left: tr("edge.left"); case .right: tr("edge.right"); case .top: tr("edge.up"); case .bottom: tr("edge.down") }
    }
    /// Combine directions with the same outcome to avoid repeating instructions.
    private var pointerNote: String {
        guard candidate == nil else { return "" }
        var nearest: [String] = [], system: [String] = []
        for (edge, preview) in previews {
            switch preview {
            case .nearestEnd: nearest.append(edgeName(edge))
            case .leftToSystem: system.append(edgeName(edge))
            default: break
            }
        }
        var messages: [String] = []
        if !nearest.isEmpty {
            let directions = nearest.joined(separator: tr("list.separator"))
            messages.append(tr(pointer.screen == main ? "preview.push" : "preview.enter", directions))
        }
        if !system.isEmpty {
            messages.append(tr("preview.outside", system.joined(separator: tr("list.separator"))))
        }
        return messages.joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                Canvas { context, size in
                    // The real diagram's layout also while a move is shown.
                    guard let layout = DiagramLayout(diagram, in: size) else { return }
                    var painter = DiagramPainter(diagram: candidate == nil ? diagram : previewDiagram ?? diagram, layout: layout,
                                                 names: Dictionary(displays.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
                                                 highlighted: highlighted)
                    if let candidate {
                        // The move is the subject: no pointer, no landings.
                        painter.arrangement = (candidate.drag.branch, arrangementLabel(candidate).map { (candidate.drag.screen, $0) }, selected, [:])
                    } else {
                        // A display alone has nowhere to land: no pointer. Its ring shows
                        // while the keys are its own.
                        if !diagram.seams.isEmpty { painter.pointer = (pointer, previews, focused && selected == nil, walked == nil) }
                        if hinting || selected != nil { painter.arrangement = ([], nil, selected, hinting ? dragHints : [:]) }
                    }
                    painter.draw(in: &context)
                }
                // What VoiceOver finds in the picture: the pointer, and each display that
                // can be moved.
                .accessibilityLabel(tr("diagram.label"))
                .accessibilityChildren {
                    if !diagram.seams.isEmpty {
                        Rectangle()
                            .accessibilityLabel(tr("diagram.pointer"))
                            .accessibilityValue(accessibilityValue)
                            .accessibilityAction(named: tr("move.up")) { nudge(0, -0.05) }
                            .accessibilityAction(named: tr("move.down")) { nudge(0, 0.05) }
                            .accessibilityAction(named: tr("move.left")) { nudge(-0.05, 0) }
                            .accessibilityAction(named: tr("move.right")) { nudge(0.05, 0) }
                    }
                    ForEach(draggable, id: \.screen) { drag in
                        Rectangle()
                            .accessibilityLabel(tr("display.relative", name(drag.screen), name(drag.parent)))
                            .accessibilityValue(positionText(drag))
                            .accessibilityAction(named: tr("diagram.enter")) { revealed.insert(drag.link) }
                            .accessibilityAdjustableAction { direction in
                                revealed.insert(drag.link)
                                switch direction {
                                case .increment: onStep(drag, 1)
                                case .decrement: onStep(drag, -1)
                                @unknown default: break
                                }
                            }
                    }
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
                        if !dragging && moving == nil {
                            guard !diagram.seams.isEmpty else { return }
                            dragStart = value.startLocation
                            pictureSize = proxy.size
                            // A write is settling: this press does nothing, to its end.
                            guard !busy else { interrupted = dragStart; return }
                            // A step still waiting (arrow keys, a stepper) is made first, so
                            // it is neither lost nor written under a drag; the press that
                            // made it do so does nothing more.
                            guard !onCommitStep() else { interrupted = dragStart; return }
                            let grabbed = display(at: value.startLocation, in: proxy.size)
                            // A press elsewhere lets go of the selected display.
                            if selected != grabbed?.drag.screen { selected = nil }
                            if let grabbed {
                                beginMove(grabbed.drag, scale: grabbed.scale, at: value.startLocation)
                            } else {
                                dragging = true
                                NSCursor.hide()
                                // A press on a display puts the pointer there; from there it is walked.
                                place(at: value.startLocation, in: proxy.size)
                                lastDrag = value.startLocation
                            }
                        }
                        if let move = moving {
                            let across = value.location.x - move.start.x, down = value.location.y - move.start.y
                            // A click is not a move.
                            guard move.plan != nil || hypot(across, down) >= 2 else { return }
                            let plan = router.plan(move.drag, to: move.from + (move.drag.vertical ? across : down) / move.scale,
                                                   snapping: !NSEvent.modifierFlags.contains(.option))
                            moving?.plan = plan
                            onPreview(plan)
                            return
                        }
                        let from = lastDrag ?? value.location
                        walk(by: CGSize(width: value.location.x - from.x, height: value.location.y - from.y), in: proxy.size)
                        lastDrag = value.location
                    }
                    .onEnded { value in release(at: value.location) })
                .onContinuousHover(coordinateSpace: .local) { phase in
                    pictureSize = proxy.size
                    switch phase {
                    case .active(let location): hover = location
                    case .ended: hover = nil
                    }
                    updateHand()
                }
            }
            .frame(height: DiagramLayout.height)
            .overlay(alignment: .topLeading) {
                if !diagram.seams.isEmpty {
                    // While a display is moved the picture and the lines on the screens show
                    // where rows would continue with correction on, whatever the switches say.
                    Text(candidate != nil ? tr("diagram.calibrating") : paused ? tr("diagram.paused") : corrected ? tr("diagram.aligned") : tr("diagram.unaligned"))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(candidate != nil ? Color.accentColor.opacity(0.3)
                                                   : paused ? Color.secondary.opacity(0.2)
                                                   : corrected ? Color.green.opacity(0.2) : Color.orange.opacity(0.2)))
                }
            }
            // Switching panes leaves nothing half made: no move, no step waiting to be applied.
            .onDisappear { pinnedEditor = nil; hover = nil; endDrag(); endMove(); selected = nil; show(.none); onCancel() }
            // A drag can stop without ending: the window closed under it (the pane
            // outlives its window), another app came forward, the last neighbor was
            // unplugged. Each must give the real pointer back.
            .onChange(of: pressed) { down in if !down { endPress() } }
            // A titled window: the settings window, not a popover closing on the very click that starts a drag.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                if (note.object as? NSWindow)?.contentViewController is SettingsTabs {
                    pinnedEditor = nil
                    revealed.removeAll()
                    interrupt(cancel: false)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in interrupt() }
            // Displays plugged, unplugged or rearranged: a pointer left on a display
            // that is gone or cut off goes back to the start, for good. A drag goes on
            // only if its pointer is still drawn where it was.
            // A display being dragged was planned for the arrangement as it was: any
            // change ends that drag, whatever the pointer does.
            .onChange(of: diagram.screens) { _ in
                let lost = walked.map { !usable($0) } ?? false
                if lost { walked = nil }
                if lost || diagram.seams.isEmpty || moving != nil { interrupt() } else { walked?.rest() }
            }
            .onChange(of: drags) { now in
                if let move = moving, now[move.drag.screen] != .success(move.drag) { interrupt() }
                revealed.formIntersection(draggable.map(\.link))
                if let pinnedEditor, !revealed.contains(pinnedEditor.link) { self.pinnedEditor = nil }
                // The selected display cannot be moved any more.
                if let selected, (try? now[selected]?.get()) == nil { self.selected = nil }
                updateHand()
            }
            // A write began under a drag (nothing here starts one, but nothing may go on
            // through one either): the drag is over.
            .onChange(of: busy) { settling in if settling && (dragging || moving != nil) { interrupt() } else { updateHand() } }
            // The keys go elsewhere: nothing stays selected for them.
            .onChange(of: focused) { has in if !has { selected = nil } }
            .modifier(PictureKeys(focused: $focused, enabled: !diagram.seams.isEmpty) { key, shift in press(key, shift: shift) })
            // The editors are siblings of the gesture surface and its arrow key handler.
            // Reserve their space even when none has been revealed yet.
            .padding(.bottom, diagram.seams.isEmpty ? 0 : DiagramLayout.editorHeight)
            .overlay {
                GeometryReader { proxy in
                    if let layout = DiagramLayout(diagram, in: CGSize(width: proxy.size.width, height: DiagramLayout.height)) {
                        let shown = draggable.filter { revealed.contains($0.link) }
                        // Follow a drag live, but keep step targets at their committed
                        // positions throughout a burst (including keyboard / VoiceOver).
                        let picture = moving != nil || busy ? previewDiagram ?? diagram : diagram
                        let centers = layout.editorCenters(in: picture, for: shown.map(\.screen))
                        ForEach(shown, id: \.link) { drag in
                            if let center = centers[drag.screen] {
                                let fixed = pinnedEditor.flatMap { $0.link == drag.link ? $0.center : nil }
                                editor(drag)
                                    .contentShape(Rectangle())
                                    .onHover { inside in
                                        if inside { pinnedEditor = (drag.link, center) }
                                        else if pinnedEditor?.link == drag.link { pinnedEditor = nil }
                                    }
                                    .position(fixed ?? center)
                            }
                        }
                    }
                }
            }
            // With multiple seams two different outcomes can appear together.
            // Reserve the same space even while the pointer has no warning.
            if !diagram.seams.isEmpty {
                let note = pointerNote
                Text(note.isEmpty ? " " : note)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(diagram.seams.count > 1 ? 2 : 1, reservesSpace: true)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(note.isEmpty)
            }
        }
    }

    private var accessibilityParts: [String] {
        [tr("preview.on", name(pointer.screen))] + previews.map { edge, preview in
            switch preview {
            case .lands(let screen, _, let deviation):
                tr("preview.lands", edgeName(edge), name(screen), DiagramPainter.deviationText(deviation, vertical: edge == .top || edge == .bottom))
            case .nearestEnd(let screen, _): tr("preview.end", edgeName(edge), name(screen))
            default: tr("preview.system", edgeName(edge))
            }
        }
    }
    private var accessibilityValue: String { accessibilityParts.joined(separator: tr("list.pause"))
    }

    /// Hiding is counted by AppKit: exactly one unhide per hide, also if the view goes
    /// away mid-drag.
    private func endDrag() {
        lastDrag = nil
        walked?.rest()
        if dragging { dragging = false; NSCursor.unhide() }
        updateHand()
    }
    /// The gesture is over: it ended (`release` deals with that) or was cancelled.
    private func endPress() {
        // Still dragging: the gesture's own end has not come, or never will. Where the
        // pointer is now is not known; `release` says, when it comes.
        if dragging || moving != nil { hover = nil }
        endDrag()
        interrupted = nil
        // A display still being dragged once the gesture's own end has had its turn:
        // the gesture was cancelled, and so is the move.
        guard let id = moving?.id else { return }
        DispatchQueue.main.async {
            guard moving?.id == id else { return }
            endMove()
            onCancel()
        }
    }
    /// The button came up, at this spot in the picture's own space.
    private func release(at location: CGPoint) {
        // No hover is reported while the button is down, and none follows when it comes
        // up outside the picture: where it came up is where the pointer is.
        hover = CGRect(origin: .zero, size: pictureSize).contains(location) ? location : nil
        endDrag()
        interrupted = nil
        guard let move = moving else { return }
        endMove()
        if let plan = move.plan, !plan.changesNothing { return onApply(plan) }
        onCancel()
        // Pressed and let go without moving: the arrow keys are this display's now.
        // Before macOS 14 no key would reach the picture, so nothing is selected there.
        if move.plan == nil, #available(macOS 14.0, *) {
            selected = move.drag.screen
            focused = true
        }
    }
    /// Something took the drag away while the button may still be down (the window
    /// closed, another app came forward, the displays changed, ESC): the rest of that
    /// press moves nothing, and no move is left half made or waiting to be applied.
    private func interrupt(cancel: Bool = true) {
        if dragging || moving != nil { interrupted = dragStart }
        // The window may be gone from under the pointer without a word: no hand is
        // left on the cursor, and none comes back until the pointer moves over the picture.
        hover = nil
        pinnedEditor = nil
        endDrag()
        endMove()
        show(.none)
        if cancel { onCancel() }
    }

    // MARK: Dragging a display

    /// The display under a press that is to be dragged, and the picture's scale: one
    /// that can be dragged, unless the press is on the demonstration pointer.
    private func display(at location: CGPoint, in size: CGSize) -> (drag: ArrangementDrag, scale: CGFloat)? {
        guard let layout = DiagramLayout(diagram, in: size), layout.scale > 0 else { return nil }
        if let tip = DiagramPainter.tip(of: pointer, in: diagram, layout: layout),
           CGRect(x: tip.x - 8, y: tip.y - 8, width: 28, height: 34).contains(location) { return nil }
        for screen in diagram.screens where layout.rect(screen.frame).contains(location) {
            if case .success(let drag)? = drags[screen.id] { return (drag, layout.scale) }
        }
        return nil
    }
    private func beginMove(_ drag: ArrangementDrag, scale: CGFloat, at start: CGPoint) {
        pinnedEditor = nil
        revealed.insert(drag.link)
        moving = DisplayMove(drag: drag, scale: scale, start: start, from: router.position(of: drag))
        // ESC puts the display back. The picture need not have the keyboard for that.
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            interrupt()
            return nil
        }
        updateHand()
    }
    private func endMove() {
        moving = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        updateHand()
    }

    // MARK: Cursor, keys and VoiceOver for the displays

    /// The one place the cursor stack is touched: what was pushed is popped before the
    /// next is pushed, so the stack is left as it was found.
    private func show(_ next: Hand) {
        guard next != hand else { return }
        if hand != .none { NSCursor.pop() }
        switch next {
        case .open: NSCursor.openHand.push()
        case .closed: NSCursor.closedHand.push()
        case .none: break
        }
        hand = next
    }
    /// Closed while a display is dragged, wherever the pointer is; open over a display
    /// that can be dragged; nothing over the demonstration pointer or while a write settles.
    private func updateHand() {
        if moving != nil { return show(.closed) }
        guard !busy, !dragging, let hover, display(at: hover, in: pictureSize) != nil else { return show(.none) }
        show(.open)
    }
    /// The displays that can be dragged, in the order they are drawn.
    private var draggable: [ArrangementDrag] {
        diagram.screens.compactMap { try? drags[$0.id]?.get() }
    }
    /// Where a display is against its parent, in words.
    private func positionText(_ drag: ArrangementDrag) -> String {
        let center = drag.centerOffset(at: position(drag))
        guard center.isFinite, abs(center) >= 0.05 else { return tr("snap.center") }
        let amount = abs(center).formatted(.number.precision(.fractionLength(0...1)))
        return tr(drag.vertical ? (center > 0 ? "center.right" : "center.left") : (center > 0 ? "center.below" : "center.above"), amount)
    }
    /// An arrow key or ESC with the picture focused. True: the key was used.
    private func press(_ key: PictureKey, shift: Bool) -> Bool {
        // A display is in the hand: the keys wait.
        guard moving == nil else { return true }
        guard let selected, case .success(let drag)? = drags[selected] else {
            // Nothing selected: the arrows walk the demonstration pointer, 1% of its display.
            switch key {
            case .up: nudge(0, -0.01)
            case .down: nudge(0, 0.01)
            case .left: nudge(-0.01, 0)
            case .right: nudge(0.01, 0)
            case .escape:
                guard candidate != nil else { return false }
                onCancel()
            }
            return true
        }
        let amount: Double = shift ? 10 : 1
        switch key {
        case .escape:
            self.selected = nil
            onCancel()
        // Only along its seam; the other two arrows do nothing.
        case .up: if !drag.vertical { onStep(drag, -amount) }
        case .down: if !drag.vertical { onStep(drag, amount) }
        case .left: if drag.vertical { onStep(drag, -amount) }
        case .right: if drag.vertical { onStep(drag, amount) }
        }
        return true
    }
    /// Where the moved display has come to, when that is worth saying.
    private func arrangementLabel(_ plan: ArrangementPlan) -> String? {
        if plan.clamped { return tr("snap.limit") }
        switch plan.snap {
        case .start: return plan.drag.vertical ? tr("snap.left") : tr("snap.top")
        case .center: return tr("snap.center")
        case .end: return plan.drag.vertical ? tr("snap.right") : tr("snap.bottom")
        case nil: return nil
        }
    }
    /// What to do with each display that can be dragged.
    private var dragHints: [String: String] {
        drags.compactMapValues { result in
            guard case .success(let drag) = result else { return nil }
            return drag.vertical ? tr("drag.horizontal") : tr("drag.vertical")
        }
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

/// Arrow keys and ESC for the picture while it has keyboard focus: they move the selected
/// display, or else the demonstration pointer. `onMoveCommand` would not do: it never
/// reports ⇧ with an arrow, nor ESC.
/// The ring is drawn in the picture itself; the system's would surround the whole
/// picture. Before macOS 14 that ring cannot be turned off, so the picture stays out of
/// the key loop there: VoiceOver's actions and the rows' fields and steppers do the same.
private struct PictureKeys: ViewModifier {
    var focused: FocusState<Bool>.Binding
    /// A display alone draws no pointer: nothing to focus or move.
    let enabled: Bool
    /// The key, and whether ⇧ is down. True: the key was used.
    let press: (PictureKey, Bool) -> Bool
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusable(enabled).focused(focused).focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .escape]) { event in
                    let key: PictureKey
                    switch event.key {
                    case .upArrow: key = .up
                    case .downArrow: key = .down
                    case .leftArrow: key = .left
                    case .rightArrow: key = .right
                    case .escape: key = .escape
                    default: return .ignored
                    }
                    return press(key, event.modifiers.contains(.shift)) ? .handled : .ignored
                }
        } else {
            content
        }
    }
}
/// The keys the picture answers to.
private enum PictureKey { case up, down, left, right, escape }

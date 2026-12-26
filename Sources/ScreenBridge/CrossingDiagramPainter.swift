import SwiftUI
import BridgeCore

/// Where the diagram's millimeters fall in the view: to scale, centered, with room for
/// the names under the displays.
struct DiagramLayout {
    static let height: CGFloat = 290
    static let labelSpace: CGFloat = 30
    static let editorHeight: CGFloat = 24
    static let editorWidth: CGFloat = 116
    static let inset: CGFloat = 12
    /// Points per millimeter at most, so one small display does not fill the pane.
    static let maximumScale: CGFloat = 1.2

    let scale: CGFloat
    let origin: CGPoint
    let bounds: CGRect
    /// The picture's own size.
    let size: CGSize

    init?(_ diagram: CrossingDiagram, in size: CGSize) {
        let bounds = diagram.bounds
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0, bounds.width.isFinite, bounds.height.isFinite else { return nil }
        let width = size.width - Self.inset * 2, height = size.height - Self.inset * 2 - Self.labelSpace
        scale = min(width / bounds.width, height / bounds.height, Self.maximumScale)
        origin = CGPoint(x: (size.width - bounds.width * scale) / 2,
                         y: Self.inset + (height - bounds.height * scale) / 2)
        self.bounds = bounds
        self.size = size
    }
    func point(_ mm: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + (mm.x - bounds.minX) * scale, y: origin.y + (mm.y - bounds.minY) * scale)
    }
    func rect(_ mm: CGRect) -> CGRect {
        CGRect(origin: point(mm.origin), size: CGSize(width: mm.width * scale, height: mm.height * scale))
    }
    /// A field follows the name of its display, including during a drag. If another
    /// display is underneath, try the sides and then the clear strip below the canvas.
    func editorCenters(in picture: CrossingDiagram, for screens: [String]) -> [String: CGPoint] {
        guard !screens.isEmpty else { return [:] }
        let frames = Dictionary(uniqueKeysWithValues: picture.screens.map { ($0.id, rect($0.frame)) })
        let w = Self.editorWidth, h = Self.editorHeight
        let area = CGRect(x: 0, y: 0, width: size.width, height: size.height + h)
        var occupied = frames.values.map { frame in
            let labelAbove = frame.maxY + Self.labelSpace > size.height
            return CGRect(x: frame.minX, y: labelAbove ? frame.minY - Self.labelSpace : frame.minY,
                          width: frame.width, height: frame.height + Self.labelSpace)
                .intersection(CGRect(origin: .zero, size: size))
        }
        var centers: [String: CGPoint] = [:]
        for id in screens {
            guard let frame = frames[id] else { continue }
            let x = min(max(frame.midX - w / 2, 0), size.width - w)
            let y = min(max(frame.midY - h / 2, 0), size.height - h)
            let options = [
                CGRect(x: x, y: min(frame.maxY + Self.labelSpace, size.height), width: w, height: h),
                CGRect(x: frame.maxX + 8, y: y, width: w, height: h),
                CGRect(x: frame.minX - w - 8, y: y, width: w, height: h),
                CGRect(x: x, y: frame.minY - h - 4, width: w, height: h)
            ]
            func available(_ box: CGRect) -> Bool {
                area.contains(box) && !occupied.contains { $0.intersects(box) }
            }
            // In a dense layout, use the closest free space in the bottom strip.
            func freeStrip() -> CGRect? {
                var result: CGRect?
                for left in stride(from: CGFloat.zero, through: size.width - w, by: 4) {
                    let box = CGRect(x: left, y: size.height, width: w, height: h)
                    if !available(box) { continue }
                    if let current = result, abs(current.minX - x) <= abs(left - x) { continue }
                    result = box
                }
                return result
            }
            let box = options.first(where: available) ?? freeStrip()
                ?? CGRect(x: x, y: size.height, width: w, height: h)
            occupied.append(box)
            centers[id] = CGPoint(x: box.midX, y: box.midY)
        }
        return centers
    }
}

/// Draws the picture from plain values: the view keeps state, gestures and accessibility.
struct DiagramPainter {
    let diagram: CrossingDiagram
    let layout: DiagramLayout
    /// Display names by id.
    let names: [String: String]
    /// The seam whose row the pointer is over.
    let highlighted: String?
    /// The demonstration pointer; nil: not drawn. `hint`: it has not been moved yet.
    var pointer: (at: DiagramPointer, previews: [(edge: ScreenEdge, preview: PointerPreview)], focused: Bool, hint: Bool)?
    /// Arranging the displays: `branch` moves together (outlined), `label` says where the
    /// one being moved has come to, `selected` has the keyboard, `hints` invite a drag.
    var arrangement: (branch: [String], label: (screen: String, text: String)?, selected: String?, hints: [String: String])?

    /// Where the demonstration pointer's tip is drawn.
    static func tip(of pointer: DiagramPointer, in diagram: CrossingDiagram, layout: DiagramLayout) -> CGPoint? {
        guard let screen = diagram.screens.first(where: { $0.id == pointer.screen }),
              screen.bounds.width > 0, screen.bounds.height > 0 else { return nil }
        let frame = layout.rect(screen.frame)
        return CGPoint(x: frame.minX + (pointer.point.x - screen.bounds.minX) / screen.bounds.width * frame.width,
                       y: frame.minY + (pointer.point.y - screen.bounds.minY) / screen.bounds.height * frame.height)
    }

    static func deviationText(_ value: Double, vertical: Bool) -> String {
        guard abs(value) >= 0.05 else { return tr("delta.aligned") }
        let amount = abs(value).formatted(.number.precision(.fractionLength(1)))
        return tr(vertical ? (value > 0 ? "delta.right" : "delta.left") : (value > 0 ? "delta.below" : "delta.above"), amount)
    }

    func draw(in context: inout GraphicsContext) {
        let frames = Dictionary(uniqueKeysWithValues: diagram.screens.map { ($0.id, layout.rect($0.frame)) })
        let lit: Set<String> = Set(diagram.seams.filter { $0.id == highlighted }.flatMap { [$0.first, $0.second] })
        func text(_ string: String, color: Color, size: CGFloat = 10, weight: Font.Weight = .regular) -> Text {
            Text(string).font(.system(size: size, weight: weight)).foregroundColor(color)
        }
        // Reserve text as we draw. On a small display, a label above the
        // frame can land exactly where a short seam puts a guide number.
        var occupied: [CGRect] = []
        func clear(_ box: CGRect) -> Bool { !occupied.contains { $0.intersects(box) } }
        // Screens.
        for screen in diagram.screens {
            guard let frame = frames[screen.id] else { continue }
            let shape = Path(roundedRect: frame, cornerRadius: 5)
            context.fill(shape, with: .color(.primary.opacity(0.06)))
            // Outlined: its seam's row is pointed at, or it is moving with a dragged display.
            let moving = arrangement?.branch.contains(screen.id) ?? false
            context.stroke(shape, with: .color(lit.contains(screen.id) || moving ? .accentColor : .secondary.opacity(0.7)),
                           lineWidth: lit.contains(screen.id) ? 2.5 : moving ? 2 : 1)
            // Name and size on two lines, the name shortened to its display's width so
            // it never runs into the neighbor.
            var label = names[screen.id] ?? tr("display.name")
            let room = max(frame.width + 12, 60)
            while label.count > 4, context.resolve(text(label, color: .secondary)).measure(in: CGSize(width: 1000, height: 40)).width > room {
                label = String(label.dropLast(2).trimmingCharacters(in: .whitespaces)) + "…"
            }
            // The preview keeps its original scale. Move both lines together to the
            // top of the display when dragging its lower edge out of the canvas.
            let space = DiagramLayout.labelSpace
            let top = frame.maxY + space <= layout.size.height ? frame.maxY : frame.minY - space
            let half = min(room / 2, layout.size.width / 2)
            let x = min(max(frame.midX, half), layout.size.width - half)
            let y = max(0, min(top, layout.size.height - space))
            occupied.append(CGRect(x: x - half, y: y, width: 2 * half, height: space))
            context.draw(text(label, color: .secondary), at: CGPoint(x: x, y: y + 9), anchor: .center)
            let size = "\(Int(screen.frame.width.rounded()))×\(Int(screen.frame.height.rounded())) mm"
            context.draw(text(size, color: .secondary), at: CGPoint(x: x, y: y + 21), anchor: .center)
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
                // At the limit several guides can share a single pixel. Keep the
                // lines, but only draw numbers with room to read them.
                let box = CGRect(x: label.x - 5, y: label.y - 7, width: 10, height: 14)
                guard clear(box) else { continue }
                occupied.append(box)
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
            let value = layer.resolve(text(Self.deviationText(line.deviation, vertical: line.vertical), color: color))
            let extent = value.measure(in: CGSize(width: 200, height: 40))
            let trailing = !line.vertical && after
            let box = CGRect(x: trailing ? label.x - extent.width : label.x, y: label.y - extent.height / 2,
                             width: extent.width, height: extent.height)
            guard clear(box) else { continue }
            occupied.append(box)
            layer.draw(value, at: label, anchor: trailing ? .trailing : .leading)
        }
        // Flag a seam that disagrees with the rest of a loop.
        for seam in diagram.seams where seam.conflicting {
            let a = layout.point(seam.anchorFirst), b = layout.point(seam.anchorSecond)
            let label = context.resolve(text(tr("diagram.mismatch"), color: .orange, weight: .semibold))
            let extent = label.measure(in: layout.size)
            let dx = extent.width / 2 + 2, dy = extent.height / 2 + 2
            let x = min(max((a.x + b.x) / 2, dx), layout.size.width - dx)
            let y = min(max(min(a.y, b.y) - 10, dy), layout.size.height - dy)
            context.draw(label, at: CGPoint(x: x, y: y), anchor: .center)
        }
        // Words on the displays, on plates so the lines under them do not get in the way.
        func plate(_ string: String, on screen: String) {
            guard let frame = frames[screen] else { return }
            let label = context.resolve(text(string, color: .white, weight: .semibold))
            let extent = label.measure(in: CGSize(width: 200, height: 40))
            // A display dragged far reaches past the picture (the layout stays as it was
            // at the press): the words go on the part still in view, and stay in view.
            let view = CGRect(origin: .zero, size: layout.size).insetBy(dx: 4, dy: 4)
            let seen = frame.intersection(view)
            let middle = seen.isNull ? CGPoint(x: frame.midX, y: frame.midY) : CGPoint(x: seen.midX, y: seen.midY)
            let width = extent.width + 10, height = extent.height + 4
            var box = CGRect(x: min(max(middle.x - width / 2, view.minX), max(view.maxX - width, view.minX)),
                             y: min(max(middle.y - height / 2, view.minY), max(view.maxY - height, view.minY)),
                             width: width, height: height)
            if !clear(box), !seen.isNull {
                let alternatives = [
                    CGRect(x: box.minX, y: seen.maxY - height - 4, width: width, height: height),
                    CGRect(x: box.minX, y: seen.minY + 4, width: width, height: height),
                    CGRect(x: seen.maxX - width - 4, y: box.minY, width: width, height: height),
                    CGRect(x: seen.minX + 4, y: box.minY, width: width, height: height)
                ]
                box = alternatives.first { seen.contains($0) && clear($0) } ?? box
            }
            context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(.accentColor))
            context.draw(label, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        }
        if let arrangement {
            // The display the arrow keys move: the ring the demonstration pointer has
            // when the keys are its own.
            if let selected = arrangement.selected, let frame = frames[selected] {
                context.stroke(Path(roundedRect: frame.insetBy(dx: -3, dy: -3), cornerRadius: 7), with: .color(.accentColor), lineWidth: 2)
            }
            for (screen, hint) in arrangement.hints where arrangement.label?.screen != screen { plate(hint, on: screen) }
            if let label = arrangement.label { plate(label.text, on: label.screen) }
        }
        // The demonstration pointer and where it lands. A display alone has nowhere to land.
        guard let pointer, !diagram.seams.isEmpty, let frame = frames[pointer.at.screen],
              let here = Self.tip(of: pointer.at, in: diagram, layout: layout) else { return }
        for (edge, preview) in pointer.previews {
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
            /// The landing is drawn a little inside the neighbor, clear of the seam; the path enters at the true height first.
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
                let label = context.resolve(text(Self.deviationText(deviation, vertical: vertical), color: .white, weight: .semibold))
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
        if pointer.focused {
            context.stroke(Path(ellipseIn: CGRect(x: here.x - 9, y: here.y - 6, width: 30, height: 30)),
                           with: .color(.accentColor), lineWidth: 2)
        }
        context.stroke(arrow, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        context.fill(arrow, with: .color(.black))
        if pointer.hint {
            let hint = context.resolve(text(tr("diagram.drag"), color: .white, weight: .semibold))
            let extent = hint.measure(in: CGSize(width: 200, height: 40))
            let plate = CGRect(x: here.x + 16, y: here.y + 6, width: extent.width + 10, height: extent.height + 4)
            context.fill(Path(roundedRect: plate, cornerRadius: 4), with: .color(.accentColor))
            context.draw(hint, at: CGPoint(x: plate.midX, y: plate.midY), anchor: .center)
        }
    }
}

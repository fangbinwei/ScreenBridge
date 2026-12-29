import SwiftUI
import BridgeCore

/// Where the diagram's millimeters fall in the view: to scale, centered, with room for
/// the names under the displays.
struct DiagramLayout {
    static let height: CGFloat = 278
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
    /// Keep both lines of a display's caption together. The gap between stacked
    /// displays scales with the picture and is usually too small for a caption.
    func labelFrames(in picture: CrossingDiagram) -> [String: CGRect] {
        let canvas = CGRect(origin: .zero, size: size)
        var occupied = picture.screens.map { rect($0.frame) }
        var labels: [String: CGRect] = [:]
        let h = Self.labelSpace
        for screen in picture.screens {
            let frame = rect(screen.frame)
            let width = min(size.width, max(frame.width, 80))
            let x = min(max(frame.midX - width / 2, 0), size.width - width)
            // Leave room for the field under a side caption without moving the
            // caption when the user first reveals that field.
            let y = min(max(frame.midY - (h + Self.editorHeight) / 2, 0), size.height - h)
            let side = Self.editorWidth
            let choices = [
                CGRect(x: x, y: frame.maxY, width: width, height: h),
                CGRect(x: x, y: frame.minY - h, width: width, height: h),
                CGRect(x: frame.maxX + 8, y: y, width: side, height: h),
                CGRect(x: frame.minX - side - 8, y: y, width: side, height: h)
            ]
            func clear(_ box: CGRect) -> Bool {
                canvas.contains(box) && !occupied.contains { $0.intersects(box) }
            }
            guard let box = choices.first(where: clear)
                    ?? freeStrip(near: frame.midX, y: size.height - h, width: side, height: h, available: clear)
            else { continue }
            labels[screen.id] = box
            occupied.append(box)
        }
        return labels
    }
    /// In a dense layout, use the closest free space in the bottom strip.
    private func freeStrip(near x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat,
                           available: (CGRect) -> Bool) -> CGRect? {
        var result: CGRect?
        for left in stride(from: CGFloat.zero, through: size.width - width, by: 4) {
            let box = CGRect(x: left, y: y, width: width, height: height)
            if !available(box) { continue }
            if let current = result, abs(current.midX - x) <= abs(box.midX - x) { continue }
            result = box
        }
        return result
    }
    /// A field follows the name of its display, including during a drag. If another
    /// display is underneath, try the sides and then the clear strip below the canvas.
    func editorCenters(in picture: CrossingDiagram, for screens: [String]) -> [String: CGPoint] {
        guard !screens.isEmpty else { return [:] }
        let frames = Dictionary(uniqueKeysWithValues: picture.screens.map { ($0.id, rect($0.frame)) })
        let w = Self.editorWidth, h = Self.editorHeight
        let area = CGRect(x: 0, y: 0, width: size.width, height: size.height + h)
        let labels = labelFrames(in: picture)
        var occupied = frames.values.map { $0.intersection(CGRect(origin: .zero, size: size)) }
        occupied.append(contentsOf: labels.values)
        var centers: [String: CGPoint] = [:]
        for id in screens {
            guard let frame = frames[id] else { continue }
            let anchor = labels[id] ?? frame
            let x = min(max(anchor.midX - w / 2, 0), size.width - w)
            let y = min(max(frame.midY - h / 2, 0), size.height - h)
            let options = [
                CGRect(x: x, y: min(anchor.maxY, size.height), width: w, height: h),
                CGRect(x: frame.maxX + 8, y: y, width: w, height: h),
                CGRect(x: frame.minX - w - 8, y: y, width: w, height: h),
                CGRect(x: x, y: frame.minY - h - 4, width: w, height: h)
            ]
            func available(_ box: CGRect) -> Bool {
                area.contains(box) && !occupied.contains { $0.intersects(box) }
            }
            let box = options.first(where: available)
                ?? freeStrip(near: anchor.midX, y: size.height, width: w, height: h, available: available)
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
    let main: String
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
        let labels = layout.labelFrames(in: diagram)
        var occupied = Array(labels.values)
        func clear(_ box: CGRect) -> Bool { !occupied.contains { $0.intersects(box) } }
        // Screens.
        for screen in diagram.screens {
            guard let frame = frames[screen.id] else { continue }
            let shape = Path(roundedRect: frame, cornerRadius: 8)
            let emphasis = lit.contains(screen.id) || arrangement?.branch.contains(screen.id) == true
                || arrangement?.selected == screen.id
            let tint: Color = screen.id == main ? .blue : .orange
            context.fill(shape, with: .color(Color(nsColor: .controlBackgroundColor)))
            context.fill(shape, with: .linearGradient(Gradient(colors: [
                tint.opacity(emphasis ? 0.21 : 0.12), tint.opacity(0.04)
            ]), startPoint: frame.origin, endPoint: CGPoint(x: frame.midX, y: frame.maxY)))
            context.stroke(shape, with: .color(emphasis ? .accentColor : tint.opacity(0.58)),
                           lineWidth: emphasis ? 2 : 1.25)
        }
        for screen in diagram.screens {
            guard let box = labels[screen.id] else { continue }
            var label = names[screen.id] ?? tr("display.name")
            while label.count > 4, context.resolve(text(label, color: .primary, size: 11, weight: .medium)).measure(in: CGSize(width: 1000, height: 40)).width > box.width {
                label = String(label.dropLast(2).trimmingCharacters(in: .whitespaces)) + "…"
            }
            context.draw(text(label, color: .primary, size: 11, weight: .medium), at: CGPoint(x: box.midX, y: box.minY + 9), anchor: .center)
            let size = "\(Int(screen.frame.width.rounded()))×\(Int(screen.frame.height.rounded())) mm"
            context.draw(text(size, color: .secondary), at: CGPoint(x: box.midX, y: box.minY + 22), anchor: .center)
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
                let number = layer.resolve(text("\(line.index + 1)", color: color, weight: .bold))
                let extent = number.measure(in: layout.size)
                let box = CGRect(x: label.x - extent.width / 2, y: label.y - extent.height / 2,
                                 width: extent.width, height: extent.height)
                guard clear(box) else { continue }
                occupied.append(box)
                layer.draw(number, at: label, anchor: .center)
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
                context.stroke(Path(roundedRect: frame.insetBy(dx: -3, dy: -3), cornerRadius: 11), with: .color(.accentColor), lineWidth: 2)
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
            let width = extent.width + 16
            // On compact diagrams leave the numbered guides clear, even if
            // the hint has to sit on the other side of the pointer.
            let positions = [here.x + 16, here.x - width - 6, frame.midX - width - 8]
            guard let plate = positions.map({
                CGRect(x: $0, y: here.y - 5, width: width, height: extent.height + 8)
            }).first(where: { frame.contains($0) && clear($0) }) else { return }
            context.fill(Path(roundedRect: plate, cornerRadius: plate.height / 2), with: .color(.accentColor))
            context.draw(hint, at: CGPoint(x: plate.midX, y: plate.midY), anchor: .center)
        }
    }
}

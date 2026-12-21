import Foundation
import CoreGraphics

/// The displays drawn to physical scale, with the alignment guides on them: what the
/// settings window shows so a person can see where the pointer lands with and without
/// position correction. All lengths are millimeters; the origin is the top left of the
/// display the picture is drawn around (the main display).
///
/// Where a display sits is this app's model of the desk, not a measurement: the system
/// arrangement fixes the middle of each shared edge, the physical sizes give the scale,
/// and a pair's offset says how far the real placement differs. It does not depend on
/// whether correction is on.
public struct CrossingDiagram {
    public struct Screen: Equatable {
        public let id: String
        /// Millimeters, in the picture.
        public let frame: CGRect
        /// Global display points, as macOS arranges it.
        public let bounds: CGRect
    }
    /// One guide on one display.
    public struct Line: Equatable {
        public let index: Int
        public let screen: String
        /// The link it crossed to get here; nil on the display it starts on.
        public let seam: String?
        /// The display it came from across `seam` (its own display where it starts).
        public let source: String
        /// "" for the main display's lines; otherwise the link whose own lines these are.
        public let group: String
        public let vertical: Bool
        public var secondary: Bool { !group.isEmpty }
        /// Millimeters in the picture: y for a row, x for a column.
        public let position: Double
        /// How far it lands from level with the same line on the display it came from:
        /// positive is lower (further right for a column). 0 where it starts.
        public let deviation: Double
    }
    public struct Seam: Equatable {
        public let id: String
        public let first: String
        public let second: String
        public let vertical: Bool
        /// The base point: the middle of the shared edge, on each side of the seam.
        public let anchorFirst: CGPoint
        public let anchorSecond: CGPoint
        /// The displays form a loop, this pair was placed by another path, and this
        /// seam's own calibration puts them somewhere else.
        public let conflicting: Bool
    }
    public let screens: [Screen]
    public let lines: [Line]
    public let seams: [Seam]

    public var bounds: CGRect {
        screens.reduce(CGRect.null) { $0.union($1.frame) }
    }
    /// A global point on some display, in the picture's millimeters.
    public func point(_ global: CGPoint) -> (screen: String, point: CGPoint)? {
        guard let screen = screens.first(where: { $0.bounds.contains(global) }) else { return nil }
        return (screen.id, screen.millimeters(global))
    }
}

extension CrossingDiagram.Screen {
    func millimeters(_ global: CGPoint) -> CGPoint {
        CGPoint(x: frame.minX + (global.x - bounds.minX) / bounds.width * frame.width,
                y: frame.minY + (global.y - bounds.minY) / bounds.height * frame.height)
    }
    /// A global coordinate along a seam (y for rows, x for columns), in millimeters.
    func millimeters(_ tangent: Double, vertical: Bool) -> Double {
        vertical ? frame.minX + (tangent - bounds.minX) / bounds.width * frame.width
                 : frame.minY + (tangent - bounds.minY) / bounds.height * frame.height
    }
}

extension CrossingDiagram.Screen {
    /// The global point of a picture point, kept on the display.
    func global(_ millimeters: CGPoint) -> CGPoint {
        let x = bounds.minX + (millimeters.x - frame.minX) / frame.width * bounds.width
        let y = bounds.minY + (millimeters.y - frame.minY) / frame.height * bounds.height
        return CGPoint(x: min(max(x, bounds.minX), bounds.maxX - 1), y: min(max(y, bounds.minY), bounds.maxY - 1))
    }
}

/// The demonstration pointer in the diagram: on one display, moved a step at a time
/// the way the real pointer moves, so it can be walked over a seam and back.
public struct DiagramPointer: Equatable {
    public var screen: String
    /// Global display points.
    public var point: CGPoint
    /// Outward travel so far against an edge that takes a push, and that edge.
    var pushed = 0.0
    var edge: ScreenEdge?
    public init(screen: String, point: CGPoint) {
        self.screen = screen
        self.point = point
    }
    /// The hand let go, or the displays changed: a push so far does not count toward the next one.
    public mutating func rest() {
        pushed = 0
        edge = nil
    }
}

/// Where the demonstration pointer in the diagram would land leaving a display.
public enum PointerPreview: Equatable {
    /// An ordinary crossing: the display, the point (mm) and how far from level.
    case lands(screen: String, at: CGPoint, deviation: Double)
    /// Beyond the neighbor's extent with crossing beyond on: the candidate entry point.
    /// Whether it happens depends on the push, which a picture cannot show.
    case nearestEnd(screen: String, at: CGPoint)
    /// Beyond the neighbor's extent with crossing beyond off: macOS decides.
    case leftToSystem
    case noNeighbor
}

extension ScreenRouter {
    public func diagram(from origin: String, count: Int = 5, gap: Double = 24) -> CrossingDiagram {
        guard let start = screens.first(where: { $0.id == origin }) else {
            return CrossingDiagram(screens: [], lines: [], seams: [])
        }
        func size(_ node: ScreenNode) -> CGSize {
            let valid = node.size.valid
            // An unusable size still gets a box, in proportion to its points.
            return CGSize(width: valid ? node.size.width : node.bounds.width / 4,
                          height: valid ? node.size.height : node.bounds.height / 4)
        }
        /// The second display's position along the seam, relative to the first's, in mm.
        func shift(_ link: ScreenLink) -> Double {
            // Position placeholder boxes at the same scale used to draw them.
            if !link.first.size.valid || !link.second.size.valid {
                let a = size(link.first), b = size(link.second)
                return link.arrangementBase(firstLength: link.vertical ? a.width : a.height,
                                            secondLength: link.vertical ? b.width : b.height)
            }
            let origin = link.secondOrigin(calibration: configuration.pairs[link.id] ?? .init(), branching: branching(link))
            return origin.isFinite ? origin : 0
        }
        func placing(_ link: ScreenLink, from placed: CGRect, firstPlaced: Bool) -> CGRect {
            let other = size(firstPlaced ? link.second : link.first)
            let along = firstPlaced ? shift(link) : -shift(link)
            if link.vertical {
                return CGRect(x: placed.minX + along, y: firstPlaced ? placed.maxY + gap : placed.minY - gap - other.height,
                              width: other.width, height: other.height)
            }
            return CGRect(x: firstPlaced ? placed.maxX + gap : placed.minX - gap - other.width, y: placed.minY + along,
                          width: other.width, height: other.height)
        }
        var frames: [String: CGRect] = [origin: CGRect(origin: .zero, size: size(start))]
        var tree: Set<String> = []
        // Each display from its parent, in the order `tree` reaches them: the same
        // parents a display is dragged along when the arrangement is changed.
        for step in self.tree(from: origin) {
            guard let placed = frames[step.parent] else { continue }
            frames[step.screen] = placing(step.link, from: placed, firstPlaced: step.link.first.id == step.parent)
            tree.insert(step.link.id)
        }
        // Displays that touch nothing: beside the rest, so they are still shown.
        var right = frames.values.map(\.maxX).max() ?? 0
        for node in screens where frames[node.id] == nil {
            let own = size(node)
            frames[node.id] = CGRect(x: right + gap * 2, y: 0, width: own.width, height: own.height)
            right += gap * 2 + own.width
        }
        let placedScreens = screens.compactMap { node in
            frames[node.id].map { CrossingDiagram.Screen(id: node.id, frame: $0, bounds: node.bounds) }
        }
        let byID = Dictionary(uniqueKeysWithValues: placedScreens.map { ($0.id, $0) })

        let seams = links.compactMap { link -> CrossingDiagram.Seam? in
            guard let first = byID[link.first.id], let second = byID[link.second.id] else { return nil }
            let middle = (link.sharedStart + link.sharedEnd) / 2
            let a = first.millimeters(middle, vertical: link.vertical), b = second.millimeters(middle, vertical: link.vertical)
            let expected = placing(link, from: first.frame, firstPlaced: true)
            let gapAlong = link.vertical ? abs(expected.minX - second.frame.minX) : abs(expected.minY - second.frame.minY)
            return CrossingDiagram.Seam(
                id: link.id, first: first.id, second: second.id, vertical: link.vertical,
                anchorFirst: link.vertical ? CGPoint(x: a, y: first.frame.maxY) : CGPoint(x: first.frame.maxX, y: a),
                anchorSecond: link.vertical ? CGPoint(x: b, y: second.frame.minY) : CGPoint(x: second.frame.minX, y: b),
                conflicting: !tree.contains(link.id) && gapAlong > 0.5)
        }

        let marks = guides(from: origin, count: count)
        func position(_ mark: GuideMark, on id: String) -> Double? {
            byID[id].map { $0.millimeters(mark.position, vertical: mark.vertical) }
        }
        var lines: [CrossingDiagram.Line] = []
        for screen in placedScreens {
            for mark in marks[screen.id] ?? [] {
                guard let own = position(mark, on: screen.id) else { continue }
                var deviation = 0.0
                if mark.seam != nil,
                   let source = marks[mark.source]?.first(where: {
                       $0.index == mark.index && $0.vertical == mark.vertical && $0.group == mark.group
                   }), let level = position(source, on: mark.source) {
                    deviation = own - level
                }
                lines.append(CrossingDiagram.Line(index: mark.index, screen: screen.id, seam: mark.seam, source: mark.source,
                                                  group: mark.group, vertical: mark.vertical, position: own, deviation: deviation))
            }
        }
        return CrossingDiagram(screens: placedScreens, lines: lines, seams: seams)
    }

    /// The demonstration pointer after the device moved by `delta` (display points).
    /// Inside its display it moves; at an edge it lands where `pointerPreview` says a
    /// real pointer would, or stays. Beyond a neighbor's extent, leaving `main` takes
    /// the engine's push (`EdgeResistance.distance`, started over by moving back in);
    /// from any other display it goes at a touch, as in the engine. Hot corners and
    /// the push's timing are not part of it.
    public func step(_ pointer: DiagramPointer, by delta: CGPoint, main: String, in diagram: CrossingDiagram) -> DiagramPointer {
        guard let source = screens.first(where: { $0.id == pointer.screen }) else { return pointer }
        let bounds = source.bounds
        let wanted = CGPoint(x: pointer.point.x + delta.x, y: pointer.point.y + delta.y)
        let kept = CGPoint(x: min(max(wanted.x, bounds.minX), bounds.maxX - 1),
                           y: min(max(wanted.y, bounds.minY), bounds.maxY - 1))
        var next = pointer
        next.point = kept
        if let edge = pointer.edge, edge.outward(delta) < 0 { next.pushed = 0 }
        // The edges it ran past, the one it ran furthest past first.
        let past: [(edge: ScreenEdge, by: Double)] = [
            (.left, bounds.minX - wanted.x), (.right, wanted.x - (bounds.maxX - 1)),
            (.top, bounds.minY - wanted.y), (.bottom, wanted.y - (bounds.maxY - 1)),
        ].filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        func landed(on id: String, at millimeters: CGPoint) -> DiagramPointer? {
            diagram.screens.first { $0.id == id }.map { DiagramPointer(screen: id, point: $0.global(millimeters)) }
        }
        for (edge, amount) in past {
            let vertical = edge == .top || edge == .bottom
            switch pointerPreview(from: source.id, at: vertical ? kept.x : kept.y, toward: edge, in: diagram) {
            case .lands(let id, let target, _):
                if let there = landed(on: id, at: target) { return there }
            case .nearestEnd(let id, let target):
                if source.id == main {
                    if next.edge != edge { next.pushed = 0 }
                    next.edge = edge
                    next.pushed += amount
                    guard next.pushed >= EdgeResistance.distance else { continue }
                }
                if let there = landed(on: id, at: target) { return there }
            case .leftToSystem, .noNeighbor:
                continue
            }
        }
        return next
    }

    /// Where a pointer leaving `origin` through `edge` at global coordinate `tangent`
    /// (y for the left and right edges, x for top and bottom) would land. One event at
    /// the edge goes through the same `cross` the engine uses, so the answer is the
    /// engine's; pushes, barriers and hot corners are not part of it.
    public func pointerPreview(from origin: String, at tangent: Double, toward edge: ScreenEdge,
                               in diagram: CrossingDiagram) -> PointerPreview {
        guard let source = screens.first(where: { $0.id == origin }),
              let own = diagram.screens.first(where: { $0.id == origin }) else { return .noNeighbor }
        let vertical = edge == .top || edge == .bottom
        let forward = edge == .right || edge == .bottom
        guard links.contains(where: { $0.vertical == vertical && (forward ? $0.first.id : $0.second.id) == origin }) else {
            return .noNeighbor
        }
        let bounds = source.bounds
        let edgeAt = forward ? (vertical ? bounds.maxY : bounds.maxX) : (vertical ? bounds.minY : bounds.minX)
        func point(_ normal: Double) -> CGPoint { vertical ? CGPoint(x: tangent, y: normal) : CGPoint(x: normal, y: tangent) }
        let step: Double = forward ? 1 : -1
        let inside = point(forward ? edgeAt - 2 : edgeAt + 1)
        let outside = point(forward ? edgeAt + 1 : edgeAt - 2)
        // On the neighbor already when one is there; otherwise macOS has stopped the
        // pointer at the edge and only the device still reports outward motion.
        let passed = screens.contains { $0.id != origin && $0.bounds.contains(outside) }
        let proposed = passed ? outside : point(forward ? edgeAt - 1 : edgeAt)
        let delta = vertical ? CGPoint(x: 0, y: 4 * step) : CGPoint(x: 4 * step, y: 0)
        let level = own.millimeters(tangent, vertical: vertical)
        func landing(_ global: CGPoint) -> PointerPreview? {
            guard let there = diagram.point(global) else { return nil }
            return .lands(screen: there.screen, at: there.point, deviation: (vertical ? there.point.x : there.point.y) - level)
        }
        switch cross(previous: inside, proposed: proposed, delta: delta) {
        case .move(let target):
            return landing(target) ?? .leftToSystem
        case .beyond(let target):
            guard configuration.crossBeyond, let there = diagram.point(target) else { return .leftToSystem }
            return .nearestEnd(screen: there.screen, at: there.point)
        case .hold:
            return .leftToSystem
        case .none:
            return passed ? (landing(outside) ?? .leftToSystem) : .leftToSystem
        }
    }
}

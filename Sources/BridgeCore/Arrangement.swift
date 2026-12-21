import Foundation
import CoreGraphics

/// Arranging displays to match the desk: a display slides along the seam it shares with
/// its parent (the display it is placed from, walking outward from the main display),
/// taking along every display behind it. Which display is beside which never changes.

/// One display as it is reached walking outward from another.
public struct Placement {
    public let screen: String, parent: String
    /// The seam it is placed across.
    public let link: ScreenLink
}

public enum ArrangementRefusal: Error, Equatable {
    /// The main display is what the others are arranged around.
    case main
    /// Not connected to the main display by shared edges.
    case detached
    /// Held from two sides: cutting its seam with its parent does not free it.
    case loop
    /// The diagram can draw a placeholder but it has no usable millimeter scale.
    case invalidSize
}

public struct ArrangementDrag: Equatable {
    public let screen: String, parent: String
    /// `ScreenLink.id` of the seam between them.
    public let link: String
    /// The seam's: true = stacked, the display slides along x.
    public let vertical: Bool
    /// `screen` and every display that moves with it, sorted.
    public let branch: [String]
    /// Whole points the branch may move along the seam from where it is; contains 0.
    public let range: ClosedRange<Int>
    /// Millimeters along the seam.
    public let parentLength: Double, childLength: Double
}

extension ScreenRouter {
    /// Every display reachable from `origin`, `origin` itself left out, in the order it is
    /// reached: breadth first, links in `links` order, the first path to a display wins.
    public func tree(from origin: String) -> [Placement] {
        guard screens.contains(where: { $0.id == origin }) else { return [] }
        var reached: Set<String> = [origin]
        var result: [Placement] = []
        var queue = [origin]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            for link in links where link.contains(current) {
                let other = link.other(current)
                guard reached.insert(other).inserted else { continue }
                result.append(Placement(screen: other, parent: current, link: link))
                queue.append(other)
            }
        }
        return result
    }

    public func arrangementDrag(of screen: String, main: String) -> Result<ArrangementDrag, ArrangementRefusal> {
        guard screen != main else { return .failure(.main) }
        guard let placed = tree(from: main).first(where: { $0.screen == screen }) else { return .failure(.detached) }
        let seam = placed.link
        // Everything still reached from it once that seam is cut moves along.
        var branch: Set<String> = [screen]
        var queue = [screen]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            for link in links where link.id != seam.id && link.contains(current) {
                let other = link.other(current)
                if branch.insert(other).inserted { queue.append(other) }
            }
        }
        guard !branch.contains(main) else { return .failure(.loop) }
        guard seam.first.size.valid, seam.second.size.valid else { return .failure(.invalidSize) }

        let before = Set(links.map(\.id))
        func legal(_ shift: Int, minimumShared: inout Double) -> Bool {
            let moved = moving(branch, by: shift, vertical: seam.vertical)
            let now = Topology.links(moved)
            let ids = Set(now.map(\.id))
            guard ids == before else { return false }
            guard let dragged = now.first(where: { $0.id == seam.id }),
                  dragged.sharedEnd - dragged.sharedStart >= minimumShared,
                  Self.overlapsPhysically(dragged) else { return false }
            for (index, a) in moved.enumerated() {
                for b in moved[(index + 1)...] {
                    let common = a.bounds.intersection(b.bounds)
                    if !common.isNull && common.width > 0 && common.height > 0 { return false }
                }
                // Displays that are not linked must not run along each other's side at
                // all. Topology.links needs more than a point in common, so it does not
                // see a sliver that macOS lets the pointer through.
                for b in moved where b.id != a.id {
                    let rows = min(a.bounds.maxY, b.bounds.maxY) - max(a.bounds.minY, b.bounds.minY)
                    if a.bounds.maxX == b.bounds.minX && rows > 0
                        && !ids.contains(ScreenLink.key(a.id, b.id, vertical: false)) { return false }
                    let columns = min(a.bounds.maxX, b.bounds.maxX) - max(a.bounds.minX, b.bounds.minX)
                    if a.bounds.maxY == b.bounds.minY && columns > 0
                        && !ids.contains(ScreenLink.key(a.id, b.id, vertical: true)) { return false }
                }
            }
            // A pre-existing narrow seam may grow one point at a time. Once it
            // reaches eight points, keep eight even at the opposite extreme.
            minimumShared = min(8, dragged.sharedEnd - dragged.sharedStart)
            return true
        }
        // The arrangement as it is is never refused; each way it grows while the next
        // point is still legal.
        let limit = Int((seam.firstSpan + seam.secondSpan).rounded(.up))
        func extent(_ direction: Int) -> Int {
            var shift = 0
            // Quartz snapped a four-point seam to a corner, but kept eight.
            var required = min(8, seam.sharedEnd - seam.sharedStart)
            while abs(shift) < limit && legal(shift + direction, minimumShared: &required) { shift += direction }
            return shift
        }
        let lower = extent(-1), upper = extent(1)
        let parentFirst = seam.first.id == placed.parent
        return .success(ArrangementDrag(screen: screen, parent: placed.parent, link: seam.id, vertical: seam.vertical,
                                        branch: branch.sorted(), range: lower...upper,
                                        parentLength: parentFirst ? seam.firstLength : seam.secondLength,
                                        childLength: parentFirst ? seam.secondLength : seam.firstLength))
    }

    /// The displays with `branch` moved `shift` points along a seam.
    func moving<Branch: Collection>(_ branch: Branch, by shift: Int, vertical: Bool) -> [ScreenNode]
    where Branch.Element == String {
        guard shift != 0 else { return screens }
        let moves = Set(branch)
        return screens.map { node in
            guard moves.contains(node.id) else { return node }
            let bounds = node.bounds.offsetBy(dx: vertical ? Double(shift) : 0, dy: vertical ? 0 : Double(shift))
            return ScreenNode(id: node.id, bounds: bounds, size: node.size)
        }
    }

    /// Whether the two displays of a seam still cover a common stretch in millimeters
    /// when nothing but the arrangement places them. Separate from `validation`, which
    /// skips the physical test while correction is off.
    static func overlapsPhysically(_ link: ScreenLink) -> Bool {
        let origin = link.secondOrigin(calibration: PairCalibration(), branching: false)
        let lower = max(0, origin), upper = min(link.firstLength, origin + link.secondLength)
        return lower.isFinite && upper.isFinite && lower < upper
    }
}

// MARK: - The plan: where a display goes, in whole points and a remainder

extension ScreenLink {
    public var shortEdge: Bool { sharedEnd - sharedStart < 100 }
}

/// Tops (left edges) level, centers level, bottoms (right edges) level.
public enum ArrangementSnap: Equatable { case start, center, end }

/// One move of a display, worked out before anything is written: the picture, the lines
/// on the screens and the write all use the same one.
public struct ArrangementPlan: Equatable {
    public let drag: ArrangementDrag
    /// Whole points the branch moves; 0 leaves the system arrangement alone.
    public let shift: Int
    /// The display's start in its parent's millimeters, after snapping and clamping.
    public let position: Double
    /// The seam's stored offset afterwards (second relative to first).
    public let offset: Double
    public let snap: ArrangementSnap?
    /// The wish lay outside `drag.range`.
    public let clamped: Bool
    /// Under 100 points of shared edge left: a hint, never a refusal.
    public let shortEdge: Bool
    public let changesNothing: Bool
    /// New global origins of the branch; empty when `shift` is 0.
    public let origins: [String: CGPoint]
    /// The seam's second display's start in the first's millimeters.
    public var seamOrigin: Double { drag.sign * position }
}

extension ArrangementDrag {
    /// +1 when the dragged display is the seam's second display, -1 when its first: the
    /// seam's own numbers are "second relative to first".
    var sign: Double { link == ScreenLink.key(parent, screen, vertical: vertical) ? 1 : -1 }
    public func snapPosition(_ snap: ArrangementSnap) -> Double {
        switch snap {
        case .start: return 0
        case .center: return (parentLength - childLength) / 2
        case .end: return parentLength - childLength
        }
    }
    /// How far its center is below (right of) the parent's.
    public func centerOffset(at position: Double) -> Double { position + (childLength - parentLength) / 2 }
    public func position(centerOffset: Double) -> Double { centerOffset - (childLength - parentLength) / 2 }
}

extension ScreenRouter {
    /// The dragged seam with the branch moved `shift` points. Only that one link is rebuilt.
    func seam(of drag: ArrangementDrag, shift: Int) -> ScreenLink? {
        guard let link = links.first(where: { $0.id == drag.link }) else { return nil }
        guard shift != 0 else { return link }
        func moved(_ node: ScreenNode) -> ScreenNode {
            guard node.id == drag.screen else { return node }
            let bounds = node.bounds.offsetBy(dx: drag.vertical ? Double(shift) : 0, dy: drag.vertical ? 0 : Double(shift))
            return ScreenNode(id: node.id, bounds: bounds, size: node.size)
        }
        let first = moved(link.first), second = moved(link.second)
        let start = link.vertical ? max(first.bounds.minX, second.bounds.minX) : max(first.bounds.minY, second.bounds.minY)
        let end = link.vertical ? min(first.bounds.maxX, second.bounds.maxX) : min(first.bounds.maxY, second.bounds.maxY)
        return ScreenLink(first: first, second: second, vertical: link.vertical, sharedStart: start, sharedEnd: end)
    }

    /// Where the display is now, in its parent's millimeters, the stored calibration included.
    public func position(of drag: ArrangementDrag) -> Double {
        guard let link = links.first(where: { $0.id == drag.link }) else { return .nan }
        return drag.sign * link.secondOrigin(calibration: configuration.pairs[link.id] ?? .init(), branching: branching(link))
    }

    /// Where it would be, moved `shift` whole points, with no offset. Rises with `shift`.
    public func reach(_ drag: ArrangementDrag, shift: Int) -> Double {
        guard let link = seam(of: drag, shift: shift) else { return .nan }
        return drag.sign * link.secondOrigin(calibration: PairCalibration(), branching: false)
    }

    /// The move that puts the display at `target` (its start in its parent's millimeters),
    /// or as near as the arrangement allows: the nearest whole point, the rest as the
    /// seam's offset. Does not depend on whether correction is on.
    public func plan(_ drag: ArrangementDrag, to target: Double, snapping: Bool = false) -> ArrangementPlan {
        let now = position(of: drag)
        func unchanged(snap: ArrangementSnap? = nil, clamped: Bool = false) -> ArrangementPlan {
            ArrangementPlan(drag: drag, shift: 0, position: now, offset: configuration.pairs[drag.link]?.offset ?? 0,
                            snap: snap, clamped: clamped,
                            shortEdge: seam(of: drag, shift: 0)?.shortEdge ?? false,
                            changesNothing: true, origins: [:])
        }
        guard now.isFinite, target.isFinite else { return unchanged() }
        let snaps: [ArrangementSnap] = [.center, .start, .end]
        guard abs(target - now) >= 0.005 else {
            // A click must not magnetize an existing near miss.
            return unchanged(snap: snapping ? snaps.first { abs(drag.snapPosition($0) - now) < 0.005 } : nil)
        }
        var wish = target
        var snap: ArrangementSnap?
        if snapping {
            // Center first: it wins a tie.
            var nearest = 3.0
            for candidate in snaps {
                let distance = abs(drag.snapPosition(candidate) - target)
                if distance < nearest || (distance == nearest && snap == nil) { nearest = distance; snap = candidate }
            }
            if let snap { wish = drag.snapPosition(snap) }
        }
        let lowest = reach(drag, shift: drag.range.lowerBound), highest = reach(drag, shift: drag.range.upperBound)
        guard lowest.isFinite, highest.isFinite, lowest <= highest else { return unchanged() }
        let within = min(max(wish, lowest), highest)
        let clamped = abs(within - wish) > 1e-9
        if clamped { snap = nil }
        wish = within
        // Already there (snapped back, or pushed against the boundary it is at): nothing
        // to write, but it still says where it is.
        guard abs(wish - now) >= 0.005 else { return unchanged(snap: snap, clamped: clamped) }
        // The first shift that reaches the wish, and the one before it.
        var low = drag.range.lowerBound, high = drag.range.upperBound
        while low < high {
            let middle = low + (high - low) / 2
            if reach(drag, shift: middle) < wish { low = middle + 1 } else { high = middle }
        }
        var shift = low
        var error = abs(reach(drag, shift: low) - wish)
        if low > drag.range.lowerBound {
            let other = abs(reach(drag, shift: low - 1) - wish)
            // Equally near: staying put wins, then the smaller move.
            let tie = abs(other - error) <= 1e-9
            if (!tie && other < error) || (tie && low != 0 && (low - 1 == 0 || abs(low - 1) < abs(low))) {
                shift = low - 1
                error = other
            }
        }
        var origins: [String: CGPoint] = [:]
        if shift != 0 {
            for node in screens where drag.branch.contains(node.id) {
                origins[node.id] = CGPoint(x: node.bounds.minX + (drag.vertical ? Double(shift) : 0),
                                           y: node.bounds.minY + (drag.vertical ? 0 : Double(shift)))
            }
        }
        return ArrangementPlan(drag: drag, shift: shift, position: wish, offset: drag.sign * (wish - reach(drag, shift: shift)),
                               snap: snap, clamped: clamped,
                               shortEdge: seam(of: drag, shift: shift)?.shortEdge ?? false,
                               changesNothing: false, origins: origins)
    }

    /// The arrangement and calibration as they are once `plan` is carried out.
    public func applying(_ plan: ArrangementPlan) -> ScreenRouter {
        guard !plan.changesNothing else { return self }
        var configuration = configuration
        configuration.pairs[plan.drag.link] = PairCalibration(alignment: "auto", offset: plan.offset)
        return ScreenRouter(screens: moving(plan.drag.branch, by: plan.shift, vertical: plan.drag.vertical),
                            configuration: configuration)
    }
}

extension ScreenRouter {
    /// `guides(from:count:)` with every position measured from its own display's top (left)
    /// edge in this router's arrangement: what an overlay window on that display draws.
    /// For a candidate arrangement the display is not there yet, so its real bounds would
    /// shift the lines a second time.
    public func localGuides(from origin: String, count: Int = 5) -> [String: [GuideMark]] {
        var result: [String: [GuideMark]] = [:]
        for (id, marks) in guides(from: origin, count: count) {
            guard let bounds = screens.first(where: { $0.id == id })?.bounds else { continue }
            result[id] = marks.map { mark in
                GuideMark(index: mark.index, vertical: mark.vertical,
                          position: mark.position - (mark.vertical ? bounds.minX : bounds.minY),
                          seam: mark.seam, source: mark.source, group: mark.group)
            }
        }
        return result
    }
}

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

        let before = Set(links.map(\.id))
        func legal(_ shift: Int) -> Bool {
            let moved = moving(branch, by: shift, vertical: seam.vertical)
            let now = Topology.links(moved)
            let ids = Set(now.map(\.id))
            guard ids == before else { return false }
            guard let dragged = now.first(where: { $0.id == seam.id }), Self.overlapsPhysically(dragged) else { return false }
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
            return true
        }
        // The arrangement as it is is never refused; each way it grows while the next
        // point is still legal.
        let limit = Int((seam.firstSpan + seam.secondSpan).rounded(.up))
        var lower = 0, upper = 0
        while lower > -limit && legal(lower - 1) { lower -= 1 }
        while upper < limit && legal(upper + 1) { upper += 1 }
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

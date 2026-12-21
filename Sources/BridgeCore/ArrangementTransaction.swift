import Foundation
import CoreGraphics

/// Writing an arrangement to the system and judging what came of it. The system does
/// not answer a write with its result: displays move a moment later, it may put them
/// somewhere else, and it may move displays nobody asked it to. So every judgment here
/// is made from what is read back, against what was there before.

/// One display as the system arranges it.
public struct ArrangedDisplay: Codable, Equatable {
    /// The display's UUID.
    public var id: String
    /// Global points.
    public var bounds: CGRect
    public var main: Bool
    /// In a mirror set.
    public var mirrored: Bool
    /// Pixels, points and rotation; equal strings are the same mode.
    public var mode: String
    public init(id: String, bounds: CGRect, main: Bool, mirrored: Bool = false, mode: String) {
        self.id = id; self.bounds = bounds; self.main = main; self.mirrored = mirrored; self.mode = mode
    }
}

/// The system's display arrangement, or a stand-in for it in checks.
public protocol DisplayArranger: AnyObject {
    /// Every online display, sorted by id: the same arrangement always reads as an equal array.
    func read() -> [ArrangedDisplay]
    /// One transaction. False: nothing was changed.
    func write(_ origins: [String: CGPoint]) -> Bool
}

public enum ArrangementOrigins {
    /// Farther from the main display than any arrangement of real displays reaches.
    static let reach = 100_000.0
    /// The origins as the whole points the system takes; nil when one of them must not
    /// be written: not a number, out of reach, or (0, 0). That is the main display's
    /// own place, and a display put there becomes the main display.
    public static func whole(_ origins: [String: CGPoint]) -> [String: (x: Int32, y: Int32)]? {
        var result: [String: (x: Int32, y: Int32)] = [:]
        for (id, origin) in origins {
            let x = origin.x.rounded(), y = origin.y.rounded()
            guard x.isFinite, y.isFinite, abs(x) <= reach, abs(y) <= reach, !(x == 0 && y == 0) else { return nil }
            result[id] = (Int32(x), Int32(y))
        }
        return result
    }
}

/// The calibration of some seams: those in `links`, of which the ones without a pair
/// have none.
public struct Calibrations: Codable, Equatable {
    public var links: [String]
    public var pairs: [String: PairCalibration]
    public init(links: [String], pairs: [String: PairCalibration]) {
        self.links = links; self.pairs = pairs
    }
}

public enum ArrangementResult: Equatable {
    /// The displays are where they were asked to be, give or take a nudge.
    case applied
    /// Nothing moved.
    case refused
    /// The displays are whole but somewhere else: shown as they are, nothing stored.
    case different
    /// A valid new topology replaced the one we were editing. Leave it alone.
    case external
    /// The result left displays apart; they were put back where they had been.
    case rolledBack
    /// The arrangement is neither what was asked nor what it was, and could not be put back.
    case broken
}

private extension Array where Element == ArrangedDisplay {
    /// The same displays in the same modes with the same main display, wherever they are.
    func sameSet(as other: [ArrangedDisplay]) -> Bool {
        guard count == other.count else { return false }
        let byID = Dictionary(other.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return allSatisfy { display in
            guard let there = byID[display.id] else { return false }
            return there.main == display.main && there.mode == display.mode && there.mirrored == display.mirrored
        }
    }
    func sameBounds(as other: [ArrangedDisplay]) -> Bool {
        let byID = Dictionary(other.map { ($0.id, $0.bounds) }, uniquingKeysWith: { first, _ in first })
        return count == other.count && allSatisfy { byID[$0.id] == $0.bounds }
    }
    /// Which displays share an edge, by seam id. Sizes play no part.
    var links: [ScreenLink] {
        Topology.links(map { ScreenNode(id: $0.id, bounds: $0.bounds, size: PhysicalSize(width: 100, height: 100)) })
    }
    /// Replacing one shared edge with another is fine if every previously
    /// connected pair can still reach each other. Ignore already isolated screens.
    func preservesConnectivity(of expected: [ScreenLink], via links: [ScreenLink]) -> Bool {
        var groups = Dictionary(map { ($0.id, $0.id) }, uniquingKeysWith: { first, _ in first })
        for link in links {
            guard let a = groups[link.first.id], let b = groups[link.second.id], a != b else { continue }
            groups = groups.mapValues { $0 == b ? a : $0 }
        }
        return expected.allSatisfy { groups[$0.first.id] == groups[$0.second.id] }
    }
    var overlapping: Bool {
        enumerated().contains { index, a in
            self[(index + 1)...].contains { b in
                let common = a.bounds.intersection(b.bounds)
                return !common.isNull && common.width > 0 && common.height > 0
            }
        }
    }
    func moved(to origins: [String: CGPoint]) -> [ArrangedDisplay] {
        map { display in
            var moved = display
            if let origin = origins[display.id] { moved.bounds.origin = origin }
            return moved
        }
    }
}

/// What a write set out to do, saved before it starts: enough to finish the job, or to
/// know there is nothing to finish, after a crash in the middle.
public struct ArrangementJournal: Codable, Equatable {
    public struct Seam: Codable, Equatable {
        public var link: String
        /// The seam's second display's start in the first's millimeters.
        public var origin: Double
        public init(link: String, origin: Double) { self.link = link; self.origin = origin }
    }
    /// The arrangement the write starts from.
    public var baseline: [ArrangedDisplay]
    /// New global origins, by display id.
    public var planned: [String: CGPoint]
    /// A drag: the seam ends up at `origin`.
    public var seam: Seam?
    /// An undo or a restore: exactly these.
    public var calibrations: Calibrations?
    public init(baseline: [ArrangedDisplay], planned: [String: CGPoint], seam: Seam? = nil, calibrations: Calibrations? = nil) {
        self.baseline = baseline; self.planned = planned; self.seam = seam; self.calibrations = calibrations
    }
    /// Some planned origin differs from the baseline's: there is something to write.
    public var moves: Bool {
        planned.contains { id, origin in baseline.first { $0.id == id }?.bounds.origin != origin }
    }
    /// What the write came to, judged from the arrangement read back. Never `.rolledBack`.
    public func outcome(after now: [ArrangedDisplay]) -> ArrangementResult {
        guard now.sameSet(as: baseline) else { return .broken }
        if moves && now.sameBounds(as: baseline) { return .refused }
        let expected = baseline.moved(to: planned)
        guard !now.overlapping else { return .broken }
        let actualLinks = now.links, expectedLinks = expected.links
        if Set(actualLinks.map(\.id)) != Set(expectedLinks.map(\.id)) {
            return now.preservesConnectivity(of: expectedLinks, via: actualLinks) ? .external : .broken
        }
        let wanted = Dictionary(expected.map { ($0.id, $0.bounds.origin) }, uniquingKeysWith: { first, _ in first })
        let near = now.allSatisfy { display in
            guard let origin = wanted[display.id] else { return false }
            return abs(display.bounds.minX - origin.x) <= 2 && abs(display.bounds.minY - origin.y) <= 2
        }
        return near ? .applied : .different
    }
    /// The configuration once the write has landed: the dragged seam's offset worked out
    /// against where the displays really are, so the display stays where the picture has
    /// it though the system may have put it a point off.
    public func completing(_ configuration: BridgeConfiguration, screens: [ScreenNode]) -> BridgeConfiguration {
        var result = configuration
        if let seam, let link = Topology.links(screens).first(where: { $0.id == seam.link }) {
            let offset = seam.origin - link.secondOrigin(calibration: PairCalibration(), branching: false)
            if offset.isFinite { result.pairs[seam.link] = PairCalibration(alignment: "auto", offset: offset) }
        }
        if let calibrations {
            for id in calibrations.links { result.pairs[id] = calibrations.pairs[id] }
        }
        return result
    }
}

/// One write and the wait for it to settle. `begin` once, then `poll` at intervals until
/// it answers. Each write, the rollback too, is given `patience` polls to settle; then
/// the arrangement is judged as it stands.
public final class ArrangementTransaction {
    private let journal: ArrangementJournal
    private let arranger: DisplayArranger
    /// What was there when the last write was made; nil when none was.
    private var beforeWrite: [ArrangedDisplay]?
    private var last: [ArrangedDisplay]?
    private var repeats = 0
    private var rollingBack = false
    /// Polls since the last write.
    private var waited = 0
    private let patience: Int

    public init(journal: ArrangementJournal, arranger: DisplayArranger, patience: Int = 40) {
        self.journal = journal
        self.arranger = arranger
        self.patience = patience
    }

    /// False: the arrangement is not the baseline any more, or the system refused.
    /// Nothing was written.
    public func begin() -> Bool {
        let now = arranger.read()
        guard now == journal.baseline else { return false }
        guard journal.moves else { return true }
        guard arranger.write(journal.planned) else { return false }
        beforeWrite = now
        return true
    }

    /// Nil while the arrangement is still settling.
    public func poll() -> ArrangementResult? {
        let now = arranger.read()
        waited += 1
        if now == last { repeats += 1 } else { last = now; repeats = 1 }
        // Nothing has moved since the write: the system may not have started. Out of
        // patience, the arrangement is judged as it stands, and put back like a settled
        // one if it leaves displays apart.
        guard repeats >= (now == beforeWrite ? 10 : 3) || waited >= patience else { return nil }
        if rollingBack { return verdict(on: now) }
        let result = journal.outcome(after: now)
        // Displays left apart are put back once, when they are still the displays the
        // baseline is about.
        guard result == .broken, now.sameSet(as: journal.baseline), !now.contains(where: \.mirrored) else { return result }
        var origins: [String: CGPoint] = [:]
        for display in journal.baseline where !display.main { origins[display.id] = display.bounds.origin }
        // The last read may have been the timeout, with origins still changing.
        // Recheck the topology immediately before any compensating write.
        let latest = arranger.read()
        let verified = journal.outcome(after: latest)
        guard verified == .broken else { return verified }
        guard latest.sameSet(as: journal.baseline), arranger.write(origins) else { return .broken }
        rollingBack = true
        beforeWrite = latest
        last = nil
        repeats = 0
        waited = 0
        return nil
    }

    /// Reads once more and judges that, settled or not. Writes nothing.
    public func finish() -> ArrangementResult { verdict(on: arranger.read()) }

    private func verdict(on now: [ArrangedDisplay]) -> ArrangementResult {
        if rollingBack { return now == journal.baseline ? .rolledBack : .broken }
        return journal.outcome(after: now)
    }
}

/// An arrangement and the calibration that goes with it, to go back to.
public struct ArrangementSnapshot: Codable, Equatable {
    public var displays: [ArrangedDisplay]
    public var calibrations: Calibrations
    public init(displays: [ArrangedDisplay], calibrations: Calibrations) {
        self.displays = displays; self.calibrations = calibrations
    }
    /// Whether going back makes sense for what is there now: the same displays in the
    /// same modes around the same main display, and no mirroring on either side.
    public func restorable(onto now: [ArrangedDisplay]) -> Bool {
        displays.sameSet(as: now) && !displays.contains(where: \.mirrored) && !now.contains(where: \.mirrored)
    }
    /// Nothing would change by going from one to the other. A seam without a pair counts
    /// as automatic with no offset: a display dragged away and back leaves exactly that.
    public func same(as other: ArrangementSnapshot) -> Bool {
        guard displays.sameSet(as: other.displays), displays.sameBounds(as: other.displays) else { return false }
        return Set(calibrations.links).union(other.calibrations.links).allSatisfy { id in
            let mine = calibrations.pairs[id] ?? PairCalibration(), theirs = other.calibrations.pairs[id] ?? PairCalibration()
            return mine.alignment == theirs.alignment && abs(mine.offset - theirs.offset) <= 1e-6
        }
    }
    /// The write that goes back to this snapshot from `now`.
    public func journal(from now: [ArrangedDisplay]) -> ArrangementJournal {
        var origins: [String: CGPoint] = [:]
        for display in displays where !display.main { origins[display.id] = display.bounds.origin }
        return ArrangementJournal(baseline: now, planned: origins, calibrations: calibrations)
    }
}

/// Previous arrangements in commit order. Only pop a step after a successful
/// undo. The read-back includes calibration, even for moves smaller than a point.
public struct ArrangementUndo {
    private var history: [ArrangementSnapshot] = []
    private var expected: ArrangementSnapshot?
    public init() {}

    public mutating func invalidateIfChanged(_ now: ArrangementSnapshot) {
        if let expected, !expected.same(as: now) { self = ArrangementUndo() }
    }

    public mutating func record(from before: ArrangementSnapshot, to after: ArrangementSnapshot) {
        invalidateIfChanged(before)
        guard before.restorable(onto: after.displays) else { self = ArrangementUndo(); return }
        guard !before.same(as: after) else { return }
        history.append(before)
        expected = after
    }

    /// The first step's pre-change state is the starting layout for this
    /// settings window. An external change also starts a new history.
    public func openingTarget(for now: ArrangementSnapshot) -> ArrangementSnapshot? {
        target(history.first, for: now)
    }

    public func target(for now: ArrangementSnapshot) -> ArrangementSnapshot? {
        target(history.last, for: now)
    }

    private func target(_ saved: ArrangementSnapshot?, for now: ArrangementSnapshot) -> ArrangementSnapshot? {
        guard let expected, expected.same(as: now), let saved,
              saved.restorable(onto: now.displays), !saved.same(as: now) else { return nil }
        return saved
    }

    public mutating func didUndo(to now: ArrangementSnapshot) {
        _ = history.popLast()
        // Quartz may round a move onto an earlier step.
        while history.last?.same(as: now) == true { history.removeLast() }
        expected = history.isEmpty ? nil : now
    }
}

public enum ArrangementSet {
    /// Names a set of displays in their modes around their main display, wherever they
    /// are arranged. Empty for a single display and while mirroring: nothing to arrange.
    public static func signature(_ displays: [ArrangedDisplay]) -> String {
        guard displays.count >= 2, !displays.contains(where: \.mirrored) else { return "" }
        let parts = displays.sorted { $0.id < $1.id }.map { "\($0.id)@\($0.mode)" }
        return parts.joined(separator: "+") + "|main=" + (displays.first(where: \.main)?.id ?? "")
    }
}

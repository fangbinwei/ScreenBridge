import Foundation
import CoreGraphics

public struct PhysicalSize: Codable, Equatable {
    public var width: Double
    public var height: Double
    /// Display orientation when the size was saved; nil for legacy values.
    public var landscape: Bool?
    public init(width: Double, height: Double, landscape: Bool? = nil) {
        self.width = width; self.height = height; self.landscape = landscape
    }
    /// From the size screens are sold by: the diagonal of the picture in inches, shared
    /// between width and height by the pixel shape (pixels are square).
    public init?(diagonalInches: Double, pixelWidth: Double, pixelHeight: Double) {
        guard diagonalInches.isFinite, diagonalInches >= 3, diagonalInches <= 200,
              pixelWidth.isFinite, pixelHeight.isFinite, pixelWidth > 0, pixelHeight > 0 else { return nil }
        let unit = diagonalInches * 25.4 / (pixelWidth * pixelWidth + pixelHeight * pixelHeight).squareRoot()
        self.init(width: pixelWidth * unit, height: pixelHeight * unit,
                  landscape: pixelWidth == pixelHeight ? nil : pixelWidth > pixelHeight)
        guard valid else { return nil }
    }
    public var diagonalInches: Double { (width * width + height * height).squareRoot() / 25.4 }
    public var valid: Bool { [width, height].allSatisfy { $0.isFinite && $0 >= 50 && $0 <= 3000 } }
    /// Follow a display rotation. Only the recorded orientation decides, so an
    /// intermediate value typed by the user (width < height on a landscape
    /// display) is never swapped. Square displays (nil) never swap.
    public func oriented(toLandscape landscape: Bool?) -> PhysicalSize {
        guard let landscape else { return self }
        guard (self.landscape ?? (width > height)) != landscape else { return self }
        return PhysicalSize(width: height, height: width, landscape: landscape)
    }
}

public struct ScreenNode {
    public let id: String
    public let bounds: CGRect
    public let size: PhysicalSize
    public init(id: String, bounds: CGRect, size: PhysicalSize) {
        self.id = id; self.bounds = bounds; self.size = size
    }
}

public struct PairCalibration: Codable, Equatable {
    public var alignment: String
    public var offset: Double
    public init(alignment: String = "auto", offset: Double = 0) {
        self.alignment = alignment; self.offset = offset
    }
}

/// What one corner of the main display does: an action code (the Dock's numbering,
/// 0 = none) and the modifier keys that must be held, as CGEventFlags bits.
public struct CornerSetting: Codable, Equatable {
    public var action: Int
    public var modifiers: UInt64
    public init(action: Int, modifiers: UInt64 = 0) { self.action = action; self.modifiers = modifiers }
}

public struct BridgeConfiguration: Codable, Equatable {
    public var sizes: [String: PhysicalSize] = [:]
    public var pairs: [String: PairCalibration] = [:]
    public var corner = 48.0
    /// Trigger area at a taken-over corner, in points (native: 4). Capped by `corner`.
    public var trigger = HotCornerGate.touchReach
    public var correctCursor = false
    /// Hot corners of the main display, keyed by ScreenCorner raw value. Nil until the
    /// app first imports the system's hot-corner settings; afterwards this app owns them.
    public var corners: [String: CornerSetting]?
    /// Cross where the neighbor has no counterpart (a taller display's extra part):
    /// enter it at the nearest end instead of stopping at the edge as macOS does.
    public var crossBeyond = true
    public init() {}

    /// A number typed into a settings field, made safe to store: whole, inside the
    /// range, and `fallback` when it is not a finite number at all.
    public static func clamped(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value.rounded(), range.lowerBound), range.upperBound)
    }

    private enum CodingKeys: String, CodingKey { case sizes, pairs, corner, trigger, correctCursor, corners, crossBeyond }
    /// One entry of a saved dictionary; an entry that cannot be read is dropped instead
    /// of failing the whole configuration.
    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }
    /// Reads what it can: a damaged entry or value falls back to its default, so one bad
    /// field never discards the other calibration, sizes and corners.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func entries<Value: Decodable>(_ key: CodingKeys) -> [String: Value]? {
            (try? values.decodeIfPresent([String: Lossy<Value>].self, forKey: key))?.compactMapValues(\.value)
        }
        func number(_ key: CodingKeys) -> Double? {
            (try? values.decodeIfPresent(Double.self, forKey: key)).flatMap { $0.isFinite ? $0 : nil }
        }
        sizes = entries(.sizes) ?? [:]
        pairs = entries(.pairs) ?? [:]
        corner = number(.corner) ?? 48
        trigger = number(.trigger) ?? HotCornerGate.touchReach
        // Absent (or unreadable as a whole): not imported yet.
        corners = entries(.corners)
        crossBeyond = (try? values.decodeIfPresent(Bool.self, forKey: .crossBeyond)) ?? true
        // Existing installations switch to corner protection without losing calibration.
        correctCursor = (try? values.decodeIfPresent(Bool.self, forKey: .correctCursor)) ?? false
    }

    /// Whether saved data is settings at all (current or oldest format), as opposed to
    /// something this app cannot interpret and should keep aside instead of overwriting.
    public static func readable(_ data: Data) -> Bool {
        let decoder = JSONDecoder()
        if (try? decoder.decode(Legacy.self, from: data)) != nil { return true }
        // The current format always writes these two; reading is lenient about the rest,
        // so without this any JSON object (a future format, a damaged oldest one) would
        // pass as settings and be overwritten with defaults.
        struct Marker: Decodable { let sizes: [String: Skipped]; let pairs: [String: Skipped] }
        struct Skipped: Decodable { init(from decoder: Decoder) throws {} }
        return (try? decoder.decode(Marker.self, from: data)) != nil
    }
    /// Whether a typed value differs from one a field shows to one decimal. Rounding for
    /// display must not read back as an edit.
    public static func sameAsShown(_ a: Double, _ b: Double) -> Bool {
        // At most half a displayed unit, allowing both representations of a tie.
        abs(a - b) <= 0.05 + 1e-10
    }
    private struct Legacy: Decodable {
        let leftID: String, rightID: String
        let leftHeight: Double, rightHeight: Double
        let alignment: String
        let offset: Double, corner: Double
    }
    public static func load(_ data: Data?) -> BridgeConfiguration {
        guard let data else { return .init() }
        let decoder = JSONDecoder()
        // The oldest format first: the current one decodes leniently and would accept it.
        guard let old = try? decoder.decode(Legacy.self, from: data) else {
            return (try? decoder.decode(Self.self, from: data)) ?? .init()
        }
        var migrated = Self()
        migrated.corner = old.corner
        migrated.pairs[ScreenLink.key(old.leftID, old.rightID, vertical: false)] = PairCalibration(
            alignment: old.alignment == "top" ? "start" : old.alignment == "bottom" ? "end" : "center",
            offset: old.offset)
        // Width zero marks legacy height-only calibration, resolved against the current
        // display's physical aspect ratio by the app before validation or routing.
        migrated.sizes[old.leftID] = PhysicalSize(width: 0, height: old.leftHeight)
        migrated.sizes[old.rightID] = PhysicalSize(width: 0, height: old.rightHeight)
        return migrated
    }
}

/// One alignment guide on one display: a row (vertical false) or a column, at a
/// global coordinate. Marks with the same `group` and `index` are one continuing line.
public struct GuideMark: Equatable {
    public let index: Int
    public let vertical: Bool
    public let position: Double
    /// The link the line crossed to reach this display; nil on the display it starts on.
    public let seam: String?
    /// The display the line came from across `seam` (this display where it starts).
    public let source: String
    /// "" for the main display's lines; otherwise the link whose own lines these are.
    public let group: String
    /// Lines of a seam the main display's lines cannot reach.
    public var secondary: Bool { !group.isEmpty }
    public init(index: Int, vertical: Bool, position: Double, seam: String? = nil, source: String, group: String = "") {
        self.index = index; self.vertical = vertical; self.position = position
        self.seam = seam; self.source = source; self.group = group
    }
}

public struct ScreenLink: Identifiable {
    public let first: ScreenNode
    public let second: ScreenNode
    public let vertical: Bool
    public let sharedStart: Double
    public let sharedEnd: Double
    public var id: String { Self.key(first.id, second.id, vertical: vertical) }
    public static func key(_ first: String, _ second: String, vertical: Bool) -> String {
        "\(vertical ? "v" : "h"):\(first):\(second)"
    }
    public func contains(_ id: String) -> Bool { first.id == id || second.id == id }
    public func other(_ id: String) -> String { first.id == id ? second.id : first.id }
    public var firstLength: Double { vertical ? first.size.width : first.size.height }
    public var secondLength: Double { vertical ? second.size.width : second.size.height }
    public func secondOrigin(calibration: PairCalibration, branching: Bool) -> Double {
        let base: Double
        switch calibration.alignment {
        case "start": base = 0
        case "end": base = firstLength - secondLength
        case "center": base = (firstLength - secondLength) / 2
        // "auto" follows System Settings > Displays > Arrange: the middle of the edge the
        // two displays share there is taken to be at the same physical height, so moving
        // a display in the arrangement moves the landing; physical scale still applies.
        default: base = arrangementBase(firstLength: firstLength, secondLength: secondLength)
        }
        return base + calibration.offset
    }
    func arrangementBase(firstLength: Double, secondLength: Double) -> Double {
        let middle = (sharedStart + sharedEnd) / 2
        return (middle - firstStart) / firstSpan * firstLength - (middle - secondStart) / secondSpan * secondLength
    }
    // Global coordinates along the shared edge (y for left/right, x for top/bottom).
    public var firstStart: Double { vertical ? first.bounds.minX : first.bounds.minY }
    public var secondStart: Double { vertical ? second.bounds.minX : second.bounds.minY }
    public var firstSpan: Double { vertical ? first.bounds.width : first.bounds.height }
    public var secondSpan: Double { vertical ? second.bounds.width : second.bounds.height }
}

extension ScreenLink {
    /// How far the display that is not `main` moves in a picture drawn around the main
    /// display when this link has `offset`: positive is down (right for stacked
    /// displays). The offset is stored as "second relative to first".
    public func neighborShift(offset: Double, main: String) -> Double {
        first.id == main || second.id != main ? offset : -offset
    }
}

extension BridgeConfiguration {
    /// Alignment is always automatic (it follows the system arrangement). A pair saved
    /// with an older mode keeps its landing: the difference becomes its offset. Only
    /// `links` — pairs whose displays are connected — can be converted; others wait.
    public func convertingAlignments(for links: [ScreenLink]) -> BridgeConfiguration {
        var result = self
        for link in links {
            guard let saved = pairs[link.id], saved.alignment != "auto" else { continue }
            let automatic = link.secondOrigin(calibration: PairCalibration(), branching: false)
            let offset = link.secondOrigin(calibration: saved, branching: false) - automatic
            guard offset.isFinite else { continue }
            result.pairs[link.id] = PairCalibration(alignment: "auto", offset: offset)
        }
        return result
    }
}

/// Discover every shared edge. Corner-only contact has no traversable edge. Never
/// create a shortcut through an intervening screen or modify the desktop layout.
public enum Topology {
    public static func links(_ screens: [ScreenNode]) -> [ScreenLink] {
        var result: [ScreenLink] = []
        for a in screens {
            for b in screens where a.id != b.id {
                let y0 = max(a.bounds.minY, b.bounds.minY), y1 = min(a.bounds.maxY, b.bounds.maxY)
                if abs(a.bounds.maxX - b.bounds.minX) <= 1 && y1 - y0 > 1 {
                    result.append(ScreenLink(first: a, second: b, vertical: false, sharedStart: y0, sharedEnd: y1))
                }
                let x0 = max(a.bounds.minX, b.bounds.minX), x1 = min(a.bounds.maxX, b.bounds.maxX)
                if abs(a.bounds.maxY - b.bounds.minY) <= 1 && x1 - x0 > 1 {
                    result.append(ScreenLink(first: a, second: b, vertical: true, sharedStart: x0, sharedEnd: x1))
                }
            }
        }
        return result.sorted { $0.id < $1.id }
    }
}

public struct ScreenRouter {
    public let screens: [ScreenNode]
    public let links: [ScreenLink]
    public let configuration: BridgeConfiguration
    public init(screens: [ScreenNode], configuration: BridgeConfiguration) {
        self.screens = screens; self.links = Topology.links(screens); self.configuration = configuration
    }
    private func sameEdge(_ a: ScreenLink, _ b: ScreenLink, screen: String) -> Bool {
        a.vertical == b.vertical && b.contains(screen) && (a.first.id == screen) == (b.first.id == screen)
    }
    public func branching(_ link: ScreenLink) -> Bool {
        links.contains { $0.id != link.id && (sameEdge(link, $0, screen: link.first.id) || sameEdge(link, $0, screen: link.second.id)) }
    }
    /// Why nothing can cross between displays right now, though the hot corners of the
    /// main display still work: one display only, or displays that share no edge.
    public var crossingUnavailable: RoutingIssue? {
        guard screens.count >= 2 else { return .singleDisplay }
        guard !links.isEmpty else { return .noSharedEdge }
        return nil
    }
    /// A setting that cannot be used. The number of displays is not one: with a single
    /// display the corners keep working (see `crossingUnavailable`).
    public var validation: RoutingIssue? {
        guard configuration.corner.isFinite,
              configuration.corner >= 0, configuration.corner <= 200 else {
            return .guardSize
        }
        guard configuration.trigger.isFinite, configuration.trigger >= 1, configuration.trigger <= 48 else {
            return .triggerSize
        }
        // Sizes and offsets only matter where something can cross.
        guard configuration.correctCursor, !links.isEmpty else { return nil }
        guard screens.allSatisfy({ $0.size.valid }) else { return .size }
        for link in links {
            let calibration = configuration.pairs[link.id] ?? .init()
            // No size limit: an offset converted from an older alignment mode can be large.
            guard calibration.offset.isFinite else { return .offset }
            guard physicalOverlap(link, calibration: calibration) != nil else {
                return .overlap
            }
        }
        return nil
    }
    /// The part of the first display's physical extent (mm from its start) that the second
    /// display also covers under `calibration`; nil when they no longer overlap.
    func physicalOverlap(_ link: ScreenLink, calibration: PairCalibration) -> (lower: Double, upper: Double)? {
        let origin = link.secondOrigin(calibration: calibration, branching: branching(link))
        let lower = max(0, origin), upper = min(link.firstLength, origin + link.secondLength)
        return lower.isFinite && upper.isFinite && lower < upper ? (lower, upper) : nil
    }
    /// Whether `offset` can be used for `link`: finite, and the two displays still
    /// overlap physically, so something can cross. An offset that fails would stop
    /// everything, hot corners included; it must be refused when typed.
    public func accepts(offset: Double, on link: ScreenLink) -> Bool {
        guard offset.isFinite else { return false }
        var calibration = configuration.pairs[link.id] ?? .init()
        calibration.offset = offset
        return physicalOverlap(link, calibration: calibration) != nil
    }
    /// The stretch of the first display (global points along the seam) from which a
    /// pointer crosses `link` into the second: where they overlap physically with
    /// correction, the shared edge without, and never another neighbor's part of the edge.
    func crossable(_ link: ScreenLink) -> (lower: Double, upper: Double)? {
        var lower = link.sharedStart, upper = link.sharedEnd
        if configuration.correctCursor {
            guard let overlap = physicalOverlap(link, calibration: configuration.pairs[link.id] ?? .init()) else { return nil }
            let from = link.firstStart + overlap.lower / link.firstLength * link.firstSpan
            let to = link.firstStart + overlap.upper / link.firstLength * link.firstSpan
            let competing = links.contains { $0.id != link.id && sameEdge(link, $0, screen: link.first.id) }
            lower = competing ? max(lower, from) : from
            upper = competing ? min(upper, to) : to
        }
        return lower < upper ? (lower, upper) : nil
    }
    /// Where a line across `link.first` at global coordinate `tangent` along the shared
    /// edge continues on `link.second`: the same mapping a crossing uses (physical with
    /// correction, the same row without). Nil where the second display has no counterpart.
    public func counterpart(of tangent: Double, on link: ScreenLink) -> Double? {
        // Without correction macOS continues a row on the same global row.
        guard configuration.correctCursor else {
            return tangent >= link.secondStart && tangent < link.secondStart + link.secondSpan ? tangent : nil
        }
        let calibration = configuration.pairs[link.id] ?? .init()
        let origin = link.secondOrigin(calibration: calibration, branching: branching(link))
        let physical = (tangent - link.firstStart) / link.firstSpan * link.firstLength
        let local = (physical - origin) / link.secondLength * link.secondSpan
        guard local.isFinite, local >= 0, local < link.secondSpan else { return nil }
        return link.secondStart + local
    }
    /// Where a row (or column) on `source` continues on the link's other display: the
    /// same mapping as `counterpart(of:on:)`, from either side. Nil where it has none.
    public func counterpart(of tangent: Double, on link: ScreenLink, from source: String) -> Double? {
        if source == link.first.id { return counterpart(of: tangent, on: link) }
        guard configuration.correctCursor else {
            return tangent >= link.firstStart && tangent < link.firstStart + link.firstSpan ? tangent : nil
        }
        let calibration = configuration.pairs[link.id] ?? .init()
        let origin = link.secondOrigin(calibration: calibration, branching: branching(link))
        let physical = (tangent - link.secondStart) / link.secondSpan * link.secondLength + origin
        let local = physical / link.firstLength * link.firstSpan
        guard local.isFinite, local >= 0, local < link.firstSpan else { return nil }
        return link.firstStart + local
    }
    /// Whether a row (or column) at `tangent` on `source` crosses `link` rather than
    /// another link on the same edge: where two neighbors share one edge, each takes
    /// the part it touches, as macOS routes the pointer.
    func routes(_ tangent: Double, over link: ScreenLink, from source: String) -> Bool {
        let competing = links.contains { $0.id != link.id && sameEdge(link, $0, screen: source) }
        return !competing || (tangent >= link.sharedStart && tangent < link.sharedEnd)
    }
    /// Alignment guides for the whole arrangement, keyed by display id, positions global.
    /// Rows (for left/right neighbors) and columns (for top/bottom neighbors) at even
    /// fractions of `origin` — the main display — are carried across every link the
    /// pointer would take, display by display, with the mapping a crossing uses; a line
    /// beyond a neighbor's extent stops. A seam those lines never cross (a display below
    /// a side neighbor, or a short shared edge) gets lines of its own, starting on its
    /// first display, so every seam can be checked.
    public func guides(from origin: String, count: Int = 5) -> [String: [GuideMark]] {
        guard let start = screens.first(where: { $0.id == origin }) else { return [:] }
        var marks: [String: [GuideMark]] = [:]
        func fractions(from begin: Double, span: Double) -> [Double] {
            (0..<count).map { begin + span * Double($0 + 1) / Double(count + 1) }
        }
        for vertical in [false, true] where links.contains(where: { $0.vertical == vertical && $0.contains(origin) }) {
            let begin = vertical ? start.bounds.minX : start.bounds.minY
            let span = vertical ? start.bounds.width : start.bounds.height
            marks[origin, default: []] += fractions(from: begin, span: span).enumerated().map {
                GuideMark(index: $0.offset, vertical: vertical, position: $0.element, source: origin)
            }
        }
        func carry(_ lines: [GuideMark], over link: ScreenLink, from current: String) -> [GuideMark] {
            lines.filter { $0.vertical == link.vertical && routes($0.position, over: link, from: current) }.compactMap { mark in
                counterpart(of: mark.position, on: link, from: current).map {
                    GuideMark(index: mark.index, vertical: mark.vertical, position: $0, seam: link.id, source: current, group: mark.group)
                }
            }
        }
        var queue = [origin]
        var reached: Set<String> = [origin]
        var crossed: Set<String> = []
        while !queue.isEmpty {
            let current = queue.removeFirst()
            for link in links where link.contains(current) {
                let other = link.other(current)
                guard !reached.contains(other) else { continue }
                let carried = carry(marks[current] ?? [], over: link, from: current)
                guard !carried.isEmpty else { continue }
                marks[other, default: []] += carried
                reached.insert(other)
                crossed.insert(link.id)
                queue.append(other)
            }
        }
        for link in links where !crossed.contains(link.id) {
            // The fifths of the first display; if none of them crosses, the stretch of
            // it that does cross, however narrow.
            var candidates = [fractions(from: link.firstStart, span: link.firstSpan)]
            if let range = crossable(link) { candidates.append(fractions(from: range.lower, span: range.upper - range.lower)) }
            for positions in candidates {
                let own = positions.enumerated().map {
                    GuideMark(index: $0.offset, vertical: link.vertical, position: $0.element, source: link.first.id, group: link.id)
                }
                let carried = carry(own, over: link, from: link.first.id)
                guard !carried.isEmpty else { continue }
                marks[link.first.id, default: []] += own
                marks[link.second.id, default: []] += carried
                break
            }
        }
        return marks
    }
    public func cross(previous: CGPoint, proposed: CGPoint, delta: CGPoint,
                      protectedCorners: Set<ScreenCorner> = []) -> Crossing {
        guard let source = screens.first(where: { $0.bounds.contains(previous) }) else { return .none }
        var candidates: [(time: Double, native: Bool, id: String, result: Crossing)] = []
        for link in links where link.contains(source.id) {
            let forward = link.first.id == source.id
            let destination = forward ? link.second : link.first
            func transformed(_ rect: CGRect) -> CGRect {
                link.vertical ? CGRect(x: rect.minY, y: rect.minX, width: rect.height, height: rect.width) : rect
            }
            func transformed(_ point: CGPoint) -> CGPoint {
                link.vertical ? CGPoint(x: point.y, y: point.x) : point
            }
            let p = transformed(previous), q = transformed(proposed)
            let d = link.vertical ? delta.y : delta.x
            let bounds = transformed(source.bounds)
            // On a split edge, honor macOS's routing segments. A single neighbor can
            // use the exposed part of that edge too, preserving offset hot-corner layouts.
            // A diagonal through the corner can end beyond the source's tangent range
            // but already on this neighbor; macOS placed it there, so the link applies.
            // (macOS clamps locations to the displays, so a crossing that ends on no
            // screen does not occur; a clamped event keeps its tangent on the source.)
            let tangent = q.y
            if !destination.bounds.contains(proposed) && !routes(tangent, over: link, from: source.id) { continue }
            let calibration = configuration.pairs[link.id] ?? .init()
            let origin = link.secondOrigin(calibration: calibration, branching: branching(link))
            let a = Surface(bounds: transformed(link.first.bounds), heightMM: link.firstLength, topMM: 0)
            let b = Surface(bounds: transformed(link.second.bounds), heightMM: link.secondLength, topMM: origin)
            // Rotation swaps the normal and tangent axes. Only the configured
            // corners on the source side of this edge can hold a crossing.
            let start: ScreenCorner = link.vertical
                ? (forward ? .bottomLeft : .topLeft) : (forward ? .topRight : .topLeft)
            let end: ScreenCorner = link.vertical
                ? (forward ? .bottomRight : .topRight) : (forward ? .bottomRight : .bottomLeft)
            let result = Mapper.cross(previous: p, proposed: q, deltaX: d, left: a, right: b,
                                      corner: configuration.corner, correctPosition: configuration.correctCursor,
                                      clearance: configuration.trigger + 1,
                                      protectStart: protectedCorners.contains(start), protectEnd: protectedCorners.contains(end))
            let mapped: Crossing
            switch result {
            case .none: continue
            case .hold(let point): mapped = .hold(transformed(point))
            case .move(let point): mapped = .move(transformed(point))
            case .beyond(let point): mapped = .beyond(transformed(point))
            }
            let distance = forward ? bounds.maxX - p.x : p.x - bounds.minX
            let movement = max(abs(q.x - p.x), abs(d), 0.001)
            candidates.append((max(0, distance) / movement, destination.bounds.contains(proposed), link.id, mapped))
        }
        // The screen macOS already placed the pointer on wins (an L-shaped layout
        // must not divert it to a perpendicular neighbor); otherwise the first
        // boundary reached by a diagonal wins.
        return candidates.sorted {
            if $0.native != $1.native { return $0.native }
            if abs($0.time - $1.time) > 0.000001 { return $0.time < $1.time }
            return $0.id < $1.id
        }.first?.result ?? .none
    }
}

public enum RoutingIssue: String, CaseIterable {
    case singleDisplay, noSharedEdge, guardSize, triggerSize, size, offset, overlap
}

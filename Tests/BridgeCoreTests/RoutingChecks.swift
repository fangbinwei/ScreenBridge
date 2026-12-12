import Foundation
import CoreGraphics
import BridgeCore

func runRoutingChecks() -> Int {
    var count = 0
    func check(_ name: String, _ body: () -> Void) {
        count += 1
        let before = failures
        body()
        print("\(failures == before ? "PASS" : "FAIL"): \(name)")
    }
    func node(_ id: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> ScreenNode {
        ScreenNode(id: id, bounds: CGRect(x: x, y: y, width: w, height: h), size: PhysicalSize(width: w / 4, height: h / 4))
    }
    func moved(_ result: Crossing, into screen: ScreenNode) -> CGPoint {
        guard case .move(let p) = result else { XCTFail("Expected move to \(screen.id)"); return .zero }
        if !screen.bounds.contains(p) { XCTFail("Wrong destination \(p), expected \(screen.id)") }
        return p
    }
    func unchanged(_ result: Crossing) {
        if case .none = result {} else { XCTFail("Expected unchanged movement") }
    }
    var correcting = BridgeConfiguration()
    correcting.correctCursor = true
    // These checks pin the physical math to center alignment; "auto" follows the arrangement.
    func centered(_ screens: [ScreenNode], offset: [String: Double] = [:]) -> BridgeConfiguration {
        var config = correcting
        for link in Topology.links(screens) {
            config.pairs[link.id] = PairCalibration(alignment: "center", offset: offset[link.id] ?? 0)
        }
        return config
    }
    let a = node("a", -1200, 0, 1200, 800)
    let b = node("b", 0, 50, 1600, 1000)
    let c = node("c", 1600, 100, 800, 1200)
    let row = ScreenRouter(screens: [a, b, c], configuration: centered([a, b, c]))
    check("Three screens discover both boundaries, no A–C shortcut") {
        XCTAssertEqual(Double(row.links.count), 2)
        if row.validation != nil { XCTFail(row.validation!) }
        if row.links.contains(where: { $0.contains("a") && $0.contains("c") }) { XCTFail("Intervening screen must not be skipped") }
    }
    check("All four directions across a three-screen row") {
        let ab = moved(row.cross(previous: CGPoint(x: -2, y: 400), proposed: CGPoint(x: 3, y: 400), delta: CGPoint(x: 5, y: 0)), into: b)
        XCTAssertEqual(ab.y, 550)
        let bc = moved(row.cross(previous: CGPoint(x: 1598, y: ab.y), proposed: CGPoint(x: 1603, y: ab.y), delta: CGPoint(x: 5, y: 0)), into: c)
        XCTAssertEqual(bc.y, 700)
        let cb = moved(row.cross(previous: CGPoint(x: 1602, y: bc.y), proposed: CGPoint(x: 1597, y: bc.y), delta: CGPoint(x: -5, y: 0)), into: b)
        XCTAssertEqual(cb.y, 550)
        let ba = moved(row.cross(previous: CGPoint(x: 2, y: cb.y), proposed: CGPoint(x: -3, y: cb.y), delta: CGPoint(x: -5, y: 0)), into: a)
        XCTAssertEqual(ba.y, 400)
    }
    let top = node("top", 0, 0, 1600, 900)
    let middle = node("middle", 200, 900, 1000, 800)
    let bottom = node("bottom", 0, 1700, 1400, 1000)
    let stack = ScreenRouter(screens: [top, middle, bottom], configuration: centered([top, middle, bottom]))
    check("Vertical crossings correct horizontal coordinates in both directions") {
        XCTAssertEqual(Double(stack.links.count), 2)
        let down = moved(stack.cross(previous: CGPoint(x: 800, y: 898), proposed: CGPoint(x: 800, y: 903), delta: CGPoint(x: 0, y: 5)), into: middle)
        XCTAssertEqual(down.x, 700)
        let up = moved(stack.cross(previous: CGPoint(x: down.x, y: 902), proposed: CGPoint(x: down.x, y: 897), delta: CGPoint(x: 0, y: -5)), into: top)
        XCTAssertEqual(up.x, 800)
        let lower = moved(stack.cross(previous: CGPoint(x: 700, y: 1698), proposed: CGPoint(x: 700, y: 1703), delta: CGPoint(x: 0, y: 5)), into: bottom)
        XCTAssertEqual(lower.x, 700)
    }
    check("Vertical corner protection") {
        let result = stack.cross(previous: CGPoint(x: 5, y: 898), proposed: CGPoint(x: 5, y: 903), delta: CGPoint(x: 0, y: 5), protectedCorners: [.bottomLeft])
        guard case .hold(let p) = result else { return XCTFail("Bottom-left corner must hold") }
        XCTAssertEqual(p.y, 899)
    }
    let tall = node("tall", 0, 0, 1000, 1000)
    let upper = node("upper", 1000, 0, 800, 500)
    let lower = node("lower", 1000, 500, 800, 500)
    let fork = ScreenRouter(screens: [tall, upper, lower], configuration: correcting)
    check("Two neighbors on one edge route by the shared segment") {
        let up = moved(fork.cross(previous: CGPoint(x: 998, y: 250), proposed: CGPoint(x: 1003, y: 250), delta: CGPoint(x: 5, y: 0)), into: upper)
        XCTAssertEqual(up.y, 250)
        let down = moved(fork.cross(previous: CGPoint(x: 998, y: 750), proposed: CGPoint(x: 1003, y: 750), delta: CGPoint(x: 5, y: 0)), into: lower)
        XCTAssertEqual(down.y, 750)
    }
    check("Split-edge automatic anchoring is reversible") {
        let p = moved(fork.cross(previous: CGPoint(x: 1002, y: 750), proposed: CGPoint(x: 997, y: 750), delta: CGPoint(x: -5, y: 0)), into: tall)
        XCTAssertEqual(p.y, 750)
    }
    check("Calibrating one pair leaves every other pair active and unchanged") {
        let config = centered([a, b, c], offset: [ScreenLink.key("a", "b", vertical: false): 2])
        let adjusted = ScreenRouter(screens: [a, b, c], configuration: config)
        let ab = moved(adjusted.cross(previous: CGPoint(x: -2, y: 400), proposed: CGPoint(x: 3, y: 400), delta: CGPoint(x: 5, y: 0)), into: b)
        XCTAssertEqual(ab.y, 542)
        let bc = moved(adjusted.cross(previous: CGPoint(x: 1598, y: 550), proposed: CGPoint(x: 1603, y: 550), delta: CGPoint(x: 5, y: 0)), into: c)
        XCTAssertEqual(bc.y, 700)
    }
    check("Four-screen grid discovers all four shared edges") {
        let grid = ScreenRouter(screens: [node("1", 0, 0, 1000, 800), node("2", 1000, 0, 1000, 800),
                                          node("3", 0, 800, 1000, 800), node("4", 1000, 800, 1000, 800)], configuration: correcting)
        XCTAssertEqual(Double(grid.links.count), 4)
    }
    check("Corner-only contact does not make a portal") {
        let diagonal = ScreenRouter(screens: [node("1", 0, 0, 1000, 800), node("2", 1000, 800, 1000, 800)], configuration: correcting)
        XCTAssertEqual(Double(diagonal.links.count), 0)
    }
    check("Outer edges and ordinary movement are untouched") {
        unchanged(row.cross(previous: CGPoint(x: -1198, y: 400), proposed: CGPoint(x: -1205, y: 400), delta: CGPoint(x: -7, y: 0)))
        unchanged(row.cross(previous: CGPoint(x: 500, y: 500), proposed: CGPoint(x: 506, y: 504), delta: CGPoint(x: 6, y: 4)))
    }
    check("Unplugged screen cannot remain a destination") {
        let unplugged = ScreenRouter(screens: [a, b], configuration: correcting)
        unchanged(unplugged.cross(previous: CGPoint(x: 1598, y: 550), proposed: CGPoint(x: 1603, y: 550), delta: CGPoint(x: 5, y: 0)))
    }
    check("Invalid size and offset reject enablement") {
        let invalid = ScreenNode(id: "bad", bounds: b.bounds, size: PhysicalSize(width: .nan, height: 200))
        if ScreenRouter(screens: [a, invalid], configuration: correcting).validation == nil { XCTFail("Invalid screen size accepted") }
        var config = correcting
        config.pairs[ScreenLink.key("a", "b", vertical: false)] = PairCalibration(offset: 2999)
        if ScreenRouter(screens: [a, b], configuration: config).validation == nil { XCTFail("Disjoint physical spans accepted") }
    }
    check("Legacy two-screen settings migrate and persist") {
        let data = Data(#"{"leftID":"a","rightID":"b","leftHeight":200,"rightHeight":250,"alignment":"top","offset":7,"corner":12}"#.utf8)
        let migrated = BridgeConfiguration.load(data)
        let pair = migrated.pairs[ScreenLink.key("a", "b", vertical: false)]
        if pair?.alignment != "start" { XCTFail("Lost legacy alignment") }
        XCTAssertEqual(pair?.offset ?? -1, 7)
        XCTAssertEqual(migrated.corner, 12)
        XCTAssertEqual(migrated.sizes["a"]?.height ?? -1, 200)
        let restored = BridgeConfiguration.load(try? JSONEncoder().encode(migrated))
        if restored != migrated { XCTFail("Settings did not survive encoding") }
    }
    check("Corners-only leaves every normal crossing unchanged") {
        let native = ScreenRouter(screens: [a, b, c], configuration: .init())
        for (p, q) in [(CGPoint(x: -2, y: 400), CGPoint(x: 3, y: 400)),
                       (CGPoint(x: 2, y: 550), CGPoint(x: -3, y: 550)),
                       (CGPoint(x: 1598, y: 550), CGPoint(x: 1603, y: 550)),
                       (CGPoint(x: 1602, y: 700), CGPoint(x: 1597, y: 700))] {
            unchanged(native.cross(previous: p, proposed: q, delta: CGPoint(x: q.x - p.x, y: 0)))
        }
        let nativeStack = ScreenRouter(screens: [top, middle, bottom], configuration: .init())
        unchanged(nativeStack.cross(previous: CGPoint(x: 800, y: 898), proposed: CGPoint(x: 800, y: 903), delta: CGPoint(x: 0, y: 5)))
    }
    check("Corners-only protects horizontal and vertical corners") {
        let native = ScreenRouter(screens: [a, b], configuration: .init())
        guard case .hold(let p) = native.cross(previous: CGPoint(x: -2, y: 5), proposed: CGPoint(x: 3, y: 5), delta: CGPoint(x: 5, y: 0), protectedCorners: [.topRight]) else {
            return XCTFail("Horizontal protection lost")
        }
        XCTAssertEqual(p.x, -1)
        let nativeStack = ScreenRouter(screens: [top, middle], configuration: .init())
        guard case .hold(let q) = nativeStack.cross(previous: CGPoint(x: 5, y: 898), proposed: CGPoint(x: 5, y: 903), delta: CGPoint(x: 0, y: 5), protectedCorners: [.bottomLeft]) else {
            return XCTFail("Vertical protection lost")
        }
        XCTAssertEqual(q.y, 899)
    }
    check("Corners-only ignores physical calibration and invalid sizes") {
        var config = BridgeConfiguration()
        config.pairs[ScreenLink.key("a", "b", vertical: false)] = PairCalibration(offset: 2999)
        let invalid = ScreenNode(id: "b", bounds: b.bounds, size: PhysicalSize(width: 0, height: .nan))
        let native = ScreenRouter(screens: [a, invalid], configuration: config)
        if native.validation != nil { XCTFail("Unused physical calibration blocked protection") }
        unchanged(native.cross(previous: CGPoint(x: -2, y: 400), proposed: CGPoint(x: 3, y: 400), delta: CGPoint(x: 5, y: 0)))
        guard case .hold = native.cross(previous: CGPoint(x: -2, y: 5), proposed: CGPoint(x: 3, y: 5), delta: CGPoint(x: 5, y: 0), protectedCorners: [.topRight]) else {
            return XCTFail("Invalid physical calibration disabled protection")
        }
    }
    check("Only configured corners hold: top-right protected, bottom-right open") {
        let left = node("left", 0, 0, 1000, 800)
        let right = node("right", 1000, 0, 1000, 800)
        let native = ScreenRouter(screens: [left, right], configuration: .init())
        guard case .hold = native.cross(previous: CGPoint(x: 998, y: 5), proposed: CGPoint(x: 1003, y: 5),
                                       delta: CGPoint(x: 5, y: 0), protectedCorners: [.topRight]) else {
            return XCTFail("Configured top-right must remain protected")
        }
        unchanged(native.cross(previous: CGPoint(x: 998, y: 795), proposed: CGPoint(x: 1003, y: 795),
                               delta: CGPoint(x: 5, y: 0), protectedCorners: [.topRight]))
        unchanged(native.cross(previous: CGPoint(x: 998, y: 5), proposed: CGPoint(x: 1003, y: 5), delta: CGPoint(x: 5, y: 0)))
    }
    check("Configured corner filtering is directional on horizontal and vertical edges") {
        let first = node("first", 0, 0, 1000, 800)
        let right = node("right", 1000, 0, 1000, 800)
        let below = node("below", 0, 800, 1000, 800)
        let horizontal = ScreenRouter(screens: [first, right], configuration: .init())
        unchanged(horizontal.cross(previous: CGPoint(x: 1002, y: 5), proposed: CGPoint(x: 997, y: 5),
                                   delta: CGPoint(x: -5, y: 0), protectedCorners: [.topRight]))
        let vertical = ScreenRouter(screens: [first, below], configuration: .init())
        unchanged(vertical.cross(previous: CGPoint(x: 995, y: 798), proposed: CGPoint(x: 995, y: 803),
                                 delta: CGPoint(x: 0, y: 5), protectedCorners: [.bottomLeft]))
        guard case .hold = vertical.cross(previous: CGPoint(x: 5, y: 802), proposed: CGPoint(x: 5, y: 797),
                                         delta: CGPoint(x: 0, y: -5), protectedCorners: [.topLeft]) else {
            return XCTFail("Configured upper corner of lower screen must hold")
        }
    }
    check("Existing settings preserve calibration and default correction off") {
        let old = Data(#"{"sizes":{"a":{"width":300,"height":200}},"pairs":{"h:a:b":{"alignment":"center","offset":7}},"corner":12}"#.utf8)
        var migrated = BridgeConfiguration.load(old)
        if migrated.correctCursor { XCTFail("Correction should default off") }
        XCTAssertEqual(migrated.corner, 12)
        XCTAssertEqual(migrated.sizes["a"]?.width ?? -1, 300)
        XCTAssertEqual(migrated.pairs["h:a:b"]?.offset ?? -1, 7)
        migrated.correctCursor = true
        if BridgeConfiguration.load(try? JSONEncoder().encode(migrated)) != migrated {
            XCTFail("Correction preference did not persist")
        }
    }
    check("One display is valid: corners keep working and only crossing waits") {
        let only = ScreenRouter(screens: [a], configuration: correcting)
        if let error = only.validation { XCTFail("Single display rejected: \(error)") }
        if only.crossingUnavailable == nil { XCTFail("Crossing reported available on one display") }
        if case .none = only.cross(previous: CGPoint(x: -3, y: 400), proposed: CGPoint(x: -1, y: 400), delta: CGPoint(x: 5, y: 0)) {} else {
            XCTFail("A single display must pass every event through")
        }
        let pair = ScreenRouter(screens: [a, b], configuration: correcting)
        if pair.crossingUnavailable != nil || pair.validation != nil { XCTFail("Two adjacent displays must be fully available") }
        // Apart: no shared edge. Still valid for corners.
        let apart = ScreenRouter(screens: [a, node("far", 5000, 0, 800, 600)], configuration: correcting)
        if apart.validation != nil || apart.crossingUnavailable == nil { XCTFail("Displays without a shared edge") }
        // An offset is judged by whether the displays still overlap physically.
        let key = ScreenLink.key("a", "b", vertical: false)
        guard let link = pair.links.first(where: { $0.id == key }) else { return XCTFail("No link") }
        if !pair.accepts(offset: 20, on: link) { XCTFail("A small offset refused") }
        if pair.accepts(offset: 5000, on: link) || pair.accepts(offset: .nan, on: link) { XCTFail("An offset without overlap accepted") }
        var wide = correcting
        wide.pairs[key] = PairCalibration(alignment: "auto", offset: 5000)
        if ScreenRouter(screens: [a, b], configuration: wide).validation != "有一组屏幕的实际区域不再重叠，请重置该连接的微调。" {
            XCTFail("No overlap must be reported as such")
        }
        // One display with an unusable size, correction on: the corners must still run.
        let odd = ScreenNode(id: "odd", bounds: a.bounds, size: PhysicalSize(width: 1, height: 1))
        if let error = ScreenRouter(screens: [odd], configuration: correcting).validation { XCTFail("Single display blocked: \(error)") }
    }
    return count
}

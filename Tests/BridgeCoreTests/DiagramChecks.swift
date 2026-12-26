import Foundation
import BridgeCore

func runDiagramChecks() -> Int {
    var count = 0
    func check(_ name: String, _ body: () -> Void) {
        count += 1
        let before = failures
        body()
        print("\(failures == before ? "PASS" : "FAIL"): \(name)")
    }
    func node(_ id: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ mmW: Double, _ mmH: Double) -> ScreenNode {
        ScreenNode(id: id, bounds: CGRect(x: x, y: y, width: w, height: h), size: PhysicalSize(width: mmW, height: mmH))
    }
    // A short display on the left and a tall display on the right share the main display's center line.
    let main = node("main", 0, 0, 2048, 1152, 595, 335)
    let laptop = node("laptop", -1512, 85, 1512, 982, 301, 196)
    let portrait = node("portrait", 2048, -384, 1080, 1920, 336, 597)
    let desk = [laptop, main, portrait]
    func router(correct: Bool, offset: [String: Double] = [:], beyond: Bool = true) -> ScreenRouter {
        var config = BridgeConfiguration()
        config.correctCursor = correct
        config.crossBeyond = beyond
        for (id, value) in offset { config.pairs[id] = PairCalibration(offset: value) }
        return ScreenRouter(screens: desk, configuration: config)
    }
    func deviation(_ diagram: CrossingDiagram, _ screen: String, _ index: Int) -> Double? {
        diagram.lines.first { $0.screen == screen && $0.index == index && $0.seam != nil }?.deviation
    }
    check("Without correction a line lands off level, more so far from the base point") {
        let diagram = router(correct: false).diagram(from: "main")
        XCTAssertEqual(deviation(diagram, "laptop", 1) ?? .nan, 17.5, accuracy: 0.6)    // lands low
        XCTAssertEqual(deviation(diagram, "laptop", 2) ?? .nan, 0, accuracy: 0.01)
        XCTAssertEqual(deviation(diagram, "laptop", 3) ?? .nan, -17.5, accuracy: 0.6)
        XCTAssertEqual(deviation(diagram, "portrait", 0) ?? .nan, -7.7, accuracy: 0.6)   // lands high
        XCTAssertEqual(deviation(diagram, "portrait", 2) ?? .nan, 0, accuracy: 0.01)
        XCTAssertEqual(deviation(diagram, "portrait", 4) ?? .nan, 7.7, accuracy: 0.6)
    }
    check("With correction every line is level, and a line beyond a short neighbor stops") {
        let diagram = router(correct: true).diagram(from: "main")
        for line in diagram.lines { XCTAssertEqual(line.deviation, 0, accuracy: 0.01) }
        if diagram.lines.filter({ $0.screen == "laptop" }).map(\.index).sorted() != [1, 2, 3] { XCTFail("laptop lines") }
        if diagram.lines.filter({ $0.screen == "portrait" }).count != 5 || diagram.lines.filter({ $0.screen == "main" }).count != 5 {
            XCTFail("Main and portrait displays carry all five")
        }
    }
    check("Displays sit where the arrangement and offsets put them, whatever the switch says") {
        let off = router(correct: false).diagram(from: "main"), on = router(correct: true).diagram(from: "main")
        if off.screens != on.screens || off.seams != on.seams { XCTFail("Placement depends on the correction switch") }
        guard let m = on.screens.first(where: { $0.id == "main" }), let d = on.screens.first(where: { $0.id == "portrait" }),
              let l = on.screens.first(where: { $0.id == "laptop" }) else { return XCTFail("Missing screens") }
        if m.frame != CGRect(x: 0, y: 0, width: 595, height: 335) { XCTFail("Main frame \(m.frame)") }
        XCTAssertEqual(d.frame.midY, m.frame.midY, accuracy: 0.01)
        XCTAssertEqual(l.frame.midY, m.frame.midY, accuracy: 0.01)
        XCTAssertEqual(d.frame.minX, m.frame.maxX + 24, accuracy: 0.01)
        XCTAssertEqual(l.frame.maxX, m.frame.minX - 24, accuracy: 0.01)
        // The base point of each seam: the middle of the shared edge, at the same height on both sides.
        for seam in on.seams {
            XCTAssertEqual(seam.anchorFirst.y, seam.anchorSecond.y, accuracy: 0.01)
            if seam.conflicting { XCTFail("A row of displays cannot conflict") }
        }
        // An offset moves the neighbor in the picture; corrected lines stay level.
        let key = ScreenLink.key("main", "portrait", vertical: false)
        let moved = router(correct: true, offset: [key: 10]).diagram(from: "main")
        XCTAssertEqual(Double(moved.screens.first { $0.id == "portrait" }?.frame.minY ?? .nan), d.frame.minY + 10, accuracy: 0.01)
        for line in moved.lines { XCTAssertEqual(line.deviation, 0, accuracy: 0.01) }
        // The laptop is the first display of its link: a positive offset lifts it.
        let left = router(correct: true, offset: [ScreenLink.key("laptop", "main", vertical: false): 10]).diagram(from: "main")
        XCTAssertEqual(Double(left.screens.first { $0.id == "laptop" }?.frame.minY ?? .nan), l.frame.minY - 10, accuracy: 0.01)
        // A huge offset still gives a finite picture.
        let far = router(correct: true, offset: [key: 5000]).diagram(from: "main")
        if !far.bounds.width.isFinite || !far.bounds.height.isFinite || far.bounds.height < 5000 { XCTFail("Bounds \(far.bounds)") }
    }
    check("Stacked displays are placed one below the other and their lines are columns") {
        let top = node("top", 0, 0, 1600, 900, 400, 225), bottom = node("bottom", 100, 900, 1400, 800, 350, 200)
        var config = BridgeConfiguration(); config.correctCursor = true
        let diagram = ScreenRouter(screens: [top, bottom], configuration: config).diagram(from: "top")
        guard let t = diagram.screens.first(where: { $0.id == "top" }), let b = diagram.screens.first(where: { $0.id == "bottom" })
        else { return XCTFail("Missing screens") }
        XCTAssertEqual(b.frame.minY, t.frame.maxY + 24, accuracy: 0.01)
        XCTAssertEqual(b.frame.midX, t.frame.minX + 800.0 / 1600 * 400, accuracy: 0.01)   // shared middle x = 800
        if diagram.lines.isEmpty || diagram.lines.contains(where: { !$0.vertical }) { XCTFail("Lines must be columns") }
        if diagram.seams.first?.vertical != true { XCTFail("Seam direction") }
    }
    check("A loop of displays whose seams disagree marks the seam that does not fit") {
        let screens = [node("a", 0, 0, 1000, 800, 300, 240), node("b", 1000, 0, 1000, 800, 300, 240),
                       node("c", 0, 800, 1000, 800, 300, 240), node("d", 1000, 800, 1000, 800, 300, 240)]
        var config = BridgeConfiguration(); config.correctCursor = true
        if ScreenRouter(screens: screens, configuration: config).diagram(from: "a").seams.contains(where: \.conflicting) {
            XCTFail("A consistent grid conflicts")
        }
        config.pairs[ScreenLink.key("c", "d", vertical: false)] = PairCalibration(offset: 20)
        let diagram = ScreenRouter(screens: screens, configuration: config).diagram(from: "a")
        if diagram.seams.filter(\.conflicting).map(\.id) != [ScreenLink.key("c", "d", vertical: false)] {
            XCTFail("Conflicting seams: \(diagram.seams.filter(\.conflicting).map(\.id))")
        }
    }
    check("The demonstration pointer lands where a real crossing would") {
        let on = router(correct: true), diagram = on.diagram(from: "main")
        guard case .lands(let screen, let point, let off) = on.pointerPreview(from: "main", at: 576, toward: .right, in: diagram)
        else { return XCTFail("No landing to the right") }
        if screen != "portrait" { XCTFail("Landed on \(screen)") }
        XCTAssertEqual(off, 0, accuracy: 0.05)
        XCTAssertEqual(point.y, 167.5, accuracy: 0.2)
        // Uncorrected: the same row, off level away from the base point.
        let native = router(correct: false)
        guard case .lands("portrait", _, let drift) = native.pointerPreview(from: "main", at: 192, toward: .right, in: native.diagram(from: "main"))
        else { return XCTFail("No native landing") }
        XCTAssertEqual(drift, -7.7, accuracy: 0.6)
        // Above the laptop: nearest end as a candidate, or left to macOS when that is off.
        guard case .nearestEnd("laptop", let entry) = on.pointerPreview(from: "main", at: 20, toward: .left, in: diagram)
        else { return XCTFail("No nearest-end candidate") }
        guard let frame = diagram.screens.first(where: { $0.id == "laptop" })?.frame else { return XCTFail("No laptop") }
        if entry.y < frame.minY || entry.y > frame.minY + 5 { XCTFail("Entry not at the laptop's top: \(entry) in \(frame)") }
        let strict = router(correct: true, beyond: false)
        if strict.pointerPreview(from: "main", at: 20, toward: .left, in: strict.diagram(from: "main")) != .leftToSystem {
            XCTFail("Beyond with the option off must be left to macOS")
        }
        if on.pointerPreview(from: "main", at: 576, toward: .top, in: diagram) != .noNeighbor { XCTFail("No display above") }
    }
    check("The demonstration pointer walks across a seam and back, landing where a real crossing would") {
        let on = router(correct: true), diagram = on.diagram(from: "main")
        func walk(_ r: ScreenRouter, _ p: DiagramPointer, _ dx: Double, _ dy: Double) -> DiagramPointer {
            r.step(p, by: CGPoint(x: dx, y: dy), main: "main", in: r.diagram(from: "main"))
        }
        func level(_ p: DiagramPointer) -> Double { diagram.point(p.point).map { Double($0.point.y) } ?? .nan }
        // Inside a display it just moves; an edge with nothing behind it stops it.
        let start = DiagramPointer(screen: "main", point: CGPoint(x: 1000, y: 300))
        let inside = walk(on, start, 10, -5)
        if inside.screen != "main" || inside.point != CGPoint(x: 1010, y: 295) { XCTFail("Inside: \(inside)") }
        let top = walk(on, start, 0, -500)
        if top.screen != "main" || top.point != CGPoint(x: 1000, y: 0) { XCTFail("Top edge: \(top)") }
        // Corrected: over the seam at the same physical height, and back to where it left.
        let edge = DiagramPointer(screen: "main", point: CGPoint(x: 2040, y: 200))
        let over = walk(on, edge, 20, 0)
        if over.screen != "portrait" || !portrait.bounds.contains(over.point) { XCTFail("Not on the portrait display: \(over)") }
        XCTAssertEqual(level(over), level(edge), accuracy: 0.5)
        let back = walk(on, over, -20, 0)
        if back.screen != "main" || !main.bounds.contains(back.point) { XCTFail("Not back on main: \(back)") }
        XCTAssertEqual(Double(back.point.y), 200, accuracy: 2)
        // Uncorrected: the same global row, as macOS does it.
        let native = router(correct: false)
        let plain = walk(native, edge, 20, 0)
        if plain.screen != "portrait" { XCTFail("Native crossing: \(plain)") }
        XCTAssertEqual(Double(plain.point.y), 200, accuracy: 0.01)
    }
    check("Past a neighbor's extent the demonstration pointer needs the same push as the real one, only leaving main") {
        let on = router(correct: true), diagram = on.diagram(from: "main")
        func walk(_ r: ScreenRouter, _ p: DiagramPointer, _ dx: Double, _ dy: Double) -> DiagramPointer {
            r.step(p, by: CGPoint(x: dx, y: dy), main: "main", in: r.diagram(from: "main"))
        }
        // Above the laptop's top: a light touch stays at main's edge.
        var pointer = walk(on, DiagramPointer(screen: "main", point: CGPoint(x: 5, y: 20)), -15, 0)
        if pointer.screen != "main" || pointer.point != CGPoint(x: 0, y: 20) { XCTFail("Light touch: \(pointer)") }
        // Backing off starts the push over.
        pointer = walk(on, pointer, -20, 0)
        pointer = walk(on, pointer, 3, 0)
        pointer = walk(on, pointer, -23, 0)
        if pointer.screen != "main" { XCTFail("A push interrupted by moving back went through: \(pointer)") }
        // Kept up, it goes through and enters at the laptop's nearest end.
        pointer = walk(on, pointer, -20, 0)
        if pointer.screen != "laptop" || !laptop.bounds.contains(pointer.point) { XCTFail("Sustained push: \(pointer)") }
        if pointer.point.y > laptop.bounds.minY + 10 { XCTFail("Not at the laptop's top: \(pointer)") }
        // A push does not outlast the drag it was part of.
        var resting = walk(on, DiagramPointer(screen: "main", point: CGPoint(x: 0, y: 20)), -30, 0)
        resting.rest()
        resting = walk(on, resting, -10, 0)
        if resting.screen != "main" { XCTFail("A push left over from an earlier drag counted: \(resting)") }
        // With the option off it never goes.
        let strict = router(correct: true, beyond: false)
        var stuck = DiagramPointer(screen: "main", point: CGPoint(x: 0, y: 20))
        for _ in 0..<10 { stuck = walk(strict, stuck, -30, 0) }
        if stuck.screen != "main" { XCTFail("Crossed beyond with the option off: \(stuck)") }
        // From the part of the portrait display above main, back to main at a touch.
        let above = DiagramPointer(screen: "portrait", point: CGPoint(x: 2050, y: -300))
        let home = walk(on, above, -10, 0)
        if home.screen != "main" || !main.bounds.contains(home.point) { XCTFail("Return from beyond: \(home)") }
        if home.point.y > 10 { XCTFail("Not at main's top: \(home)") }
        _ = diagram
    }
    check("A point on a display converts to the picture's millimeters") {
        let diagram = router(correct: true).diagram(from: "main")
        guard let center = diagram.point(CGPoint(x: 1024, y: 576)) else { return XCTFail("No point") }
        if center.screen != "main" { XCTFail("Wrong screen") }
        XCTAssertEqual(center.point.x, 297.5, accuracy: 0.01)
        XCTAssertEqual(center.point.y, 167.5, accuracy: 0.01)
        if diagram.point(CGPoint(x: 9000, y: 9000)) != nil { XCTFail("Point off every display") }
    }
    check("A display alone, or two that only touch at a corner, has no seam, line or landing") {
        let alone = ScreenRouter(screens: [main], configuration: .init())
        let picture = alone.diagram(from: "main")
        if picture.screens.count != 1 || !picture.seams.isEmpty || !picture.lines.isEmpty { XCTFail("Lone display picture") }
        for edge in [ScreenEdge.left, .right, .top, .bottom] {
            if alone.pointerPreview(from: "main", at: 400, toward: edge, in: picture) != .noNeighbor { XCTFail("Landing on \(edge)") }
        }
        // Corner to corner: both are drawn, nothing joins them.
        let diagonal = node("diagonal", 2048, 1152, 1080, 1920, 336, 597)
        let apart = ScreenRouter(screens: [main, diagonal], configuration: .init()).diagram(from: "main")
        if !apart.seams.isEmpty { XCTFail("Seam between displays that only touch at a corner") }
    }
    check("A hand-entered size that does not follow the pixels survives saving and still converts") {
        var config = BridgeConfiguration()
        config.sizes["portrait"] = PhysicalSize(width: 400, height: 597)         // not 1080:1920
        let saved = BridgeConfiguration.load(try? JSONEncoder().encode(config))
        guard let size = saved.sizes["portrait"] else { return XCTFail("Size lost") }
        if abs(size.width - 400) > 0.001 || abs(size.height - 597) > 0.001 { XCTFail("Size changed: \(size)") }
        var corrected = saved
        corrected.correctCursor = true
        let stretched = ScreenNode(id: "portrait", bounds: portrait.bounds, size: size)
        if ScreenRouter(screens: [main, stretched], configuration: corrected).validation != nil { XCTFail("Stretched size refused") }
    }
    return count
}

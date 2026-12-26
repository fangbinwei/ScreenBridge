import Foundation
import CoreGraphics
import BridgeCore

/// Arranging displays by dragging them in the picture: who can be dragged and how far,
/// the whole-point solve, and how a write to the system is judged.
func runArrangementChecks() -> Int {
    var count = 0
    func check(_ name: String, _ body: () -> Void) {
        count += 1
        let before = failures
        body()
        print("\(failures == before ? "PASS" : "FAIL"): \(name)")
    }
    func expect(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        if !condition { XCTFail(message, file: file, line: line) }
    }
    func node(_ id: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ mmW: Double, _ mmH: Double) -> ScreenNode {
        ScreenNode(id: id, bounds: CGRect(x: x, y: y, width: w, height: h), size: PhysicalSize(width: mmW, height: mmH))
    }
    // Exercise a centered row, a chain, a 2×2 loop with a tail on `b`,
    // two neighbors sharing an edge, and a vertical stack.
    let main = node("main", 0, 0, 2048, 1152, 595, 335)
    let desk = [node("laptop", -1512, 85, 1512, 982, 301, 196), main, node("portrait", 2048, -384, 1080, 1920, 336, 597)]
    let chain = [node("m", 0, 0, 2000, 1000, 500, 250), node("b", 2000, 100, 1600, 900, 400, 225),
                 node("c", 3600, 300, 1200, 800, 300, 200)]
    let grid = [node("a", 0, 0, 1000, 800, 300, 240), node("b", 1000, 0, 1000, 800, 300, 240),
                node("c", 0, 800, 1000, 800, 300, 240), node("d", 1000, 800, 1000, 800, 300, 240),
                node("e", 2000, 100, 800, 600, 240, 180)]
    let split = [node("m", 0, 0, 2000, 1200, 500, 300), node("r1", 2000, 0, 1000, 500, 250, 125),
                 node("r2", 2000, 600, 1000, 600, 250, 150)]
    let stack = [node("top", 0, 0, 1600, 900, 400, 225), node("bottom", 100, 900, 1400, 800, 350, 200)]

    func on(_ screens: [ScreenNode], correct: Bool = true, pairs: [String: PairCalibration] = [:]) -> ScreenRouter {
        var config = BridgeConfiguration()
        config.correctCursor = correct
        config.pairs = pairs
        return ScreenRouter(screens: screens, configuration: config)
    }
    /// The drag of a display that can be dragged; a failure counts against the check.
    func drag(_ router: ScreenRouter, _ screen: String, main: String,
              file: StaticString = #filePath, line: UInt = #line) -> ArrangementDrag? {
        guard case .success(let found) = router.arrangementDrag(of: screen, main: main) else {
            XCTFail("\(screen) should be draggable", file: file, line: line)
            return nil
        }
        return found
    }
    func refusal(_ router: ScreenRouter, _ screen: String, main: String) -> ArrangementRefusal? {
        guard case .failure(let why) = router.arrangementDrag(of: screen, main: main) else { return nil }
        return why
    }

    check("A neighbor of the main display can be dragged along its seam") {
        let router = on(desk)
        if let portrait = drag(router, "portrait", main: "main") {
            expect(portrait.parent == "main" && portrait.link == "h:main:portrait" && !portrait.vertical, "the portrait display hangs off the main display")
            expect(portrait.branch == ["portrait"], "only the portrait display moves, got \(portrait.branch)")
            expect(portrait.range == -1528...1528, "got \(portrait.range)")
            XCTAssertEqual(portrait.parentLength, 335)
            XCTAssertEqual(portrait.childLength, 597)
        }
        if let laptop = drag(router, "laptop", main: "main") {
            expect(laptop.link == "h:laptop:main" && laptop.parent == "main", "the laptop is the seam's first display")
            expect(laptop.range == -1059...1059, "got \(laptop.range)")
        }
        expect(refusal(router, "main", main: "main") == .main, "the main display stays")
    }
    check("A display behind another moves with it") {
        let router = on(chain)
        let tree = router.tree(from: "m")
        expect(tree.map(\.screen) == ["b", "c"] && tree.map(\.parent) == ["m", "b"], "placed in the order they are reached")
        if let b = drag(router, "b", main: "m") {
            expect(b.branch == ["b", "c"], "got \(b.branch)")
            expect(b.range == -992...892, "got \(b.range)")
        }
        if let c = drag(router, "c", main: "m") {
            expect(c.parent == "b" && c.branch == ["c"], "the far display slides along the middle one")
        }
    }
    check("A display in a loop cannot be dragged; a tail hanging off the loop can") {
        let router = on(grid)
        for inLoop in ["b", "c", "d"] {
            expect(refusal(router, inLoop, main: "a") == .loop, "\(inLoop) is held from two sides")
        }
        if let e = drag(router, "e", main: "a") {
            expect(e.parent == "b" && e.branch == ["e"], "the tail hangs off b")
            // At 100 its corner meets d's. One point further its left side would run along
            // d's right side for a point, which Topology.links does not see.
            expect(e.range == -692...100, "got \(e.range)")
        }
    }
    check("Two neighbors on one edge stop short of each other") {
        if let r1 = drag(on(split), "r1", main: "m") { expect(r1.range == -492...98, "got \(r1.range)") }
    }
    check("A display that only touches at a corner is not part of it") {
        let router = on([main, node("diagonal", 2048, 1152, 1080, 1920, 336, 597)])
        expect(refusal(router, "diagonal", main: "main") == .detached, "corner contact is no seam")
    }
    check("Stacked displays slide sideways") {
        if let bottom = drag(on(stack), "bottom", main: "top") {
            expect(bottom.vertical && bottom.link == "v:top:bottom", "got \(bottom.link)")
        }
    }

    // MARK: The plan: position, snapping, whole points and the remainder

    func frame(_ diagram: CrossingDiagram, _ id: String) -> CGRect {
        diagram.screens.first { $0.id == id }?.frame ?? .null
    }
    check("Where a display is") {
        let router = on(desk)
        guard let portrait = drag(router, "portrait", main: "main"), let laptop = drag(router, "laptop", main: "main") else { return }
        XCTAssertEqual(router.position(of: portrait), -131, accuracy: 0.01)
        XCTAssertEqual(router.position(of: laptop), 69.5, accuracy: 0.01)
        XCTAssertEqual(portrait.centerOffset(at: router.position(of: portrait)), 0, accuracy: 0.01)
        XCTAssertEqual(laptop.centerOffset(at: router.position(of: laptop)), 0, accuracy: 0.01)
        XCTAssertEqual(portrait.position(centerOffset: portrait.centerOffset(at: 12.3)), 12.3, accuracy: 1e-9)
    }
    check("Every reachable position is hit exactly, a point at most from the arrangement") {
        let router = on(desk)
        guard let portrait = drag(router, "portrait", main: "main") else { return }
        let lo = router.reach(portrait, shift: portrait.range.lowerBound), hi = router.reach(portrait, shift: portrait.range.upperBound)
        let before = Set(router.links.map(\.id))
        for (index, target) in stride(from: lo + 0.2, to: hi, by: 7.3).enumerated() {
            let plan = router.plan(portrait, to: target)
            XCTAssertEqual(plan.position, target, accuracy: 1e-9)
            expect(!plan.clamped, "\(target) is within reach")
            expect(abs(plan.offset) <= 0.5 * 597.0 / 1920 + 1e-9, "the remainder \(plan.offset) is more than half a point at \(target)")
            let moved = router.applying(plan)
            XCTAssertEqual(moved.position(of: portrait), target, accuracy: 1e-9)
            expect(Set(moved.links.map(\.id)) == before, "the seams changed at \(target)")
            guard index % 40 == 5, let again = drag(moved, "portrait", main: "main") else { continue }
            expect(again.range == (portrait.range.lowerBound - plan.shift)...(portrait.range.upperBound - plan.shift),
                   "the same boundaries seen from the new place, got \(again.range)")
            expect(moved.plan(again, to: target).changesNothing, "planning the same position again changes nothing")
        }
    }
    check("The position rises with every point, without a jump") {
        let router = on(desk)
        for (screen, step) in [("portrait", 597.0 / 1920), ("laptop", 335.0 / 1152)] {
            guard let found = drag(router, screen, main: "main") else { continue }
            var worst = (least: Double.infinity, most: 0.0)
            for shift in found.range.lowerBound..<found.range.upperBound {
                let rise = router.reach(found, shift: shift + 1) - router.reach(found, shift: shift)
                worst = (min(worst.least, rise), max(worst.most, rise))
            }
            expect(worst.least > 0, "\(screen) must move further with every point, least rise \(worst.least)")
            expect(worst.most <= step + 1e-9, "\(screen) jumps \(worst.most) mm in one point")
        }
    }
    check("Centered means centered") {
        let low = [desk[0], main, node("portrait", 2048, -300, 1080, 1920, 336, 597)]
        let router = on(low)
        guard let portrait = drag(router, "portrait", main: "main") else { return }
        let diagram = router.applying(router.plan(portrait, to: portrait.snapPosition(.center))).diagram(from: "main")
        XCTAssertEqual(frame(diagram, "portrait").midY, frame(diagram, "main").midY, accuracy: 0.01)
        for line in diagram.lines { XCTAssertEqual(line.deviation, 0, accuracy: 0.01) }
    }
    check("The left neighbor moves the way it is dragged") {
        let router = on(desk)
        guard let laptop = drag(router, "laptop", main: "main") else { return }
        let plan = router.plan(laptop, to: router.position(of: laptop) + 10)
        expect(plan.shift > 0, "down on the desk is down in the system, got \(plan.shift)")
        expect(plan.origins["laptop"] == CGPoint(x: -1512, y: 85 + Double(plan.shift)), "got \(String(describing: plan.origins["laptop"]))")
        let moved = router.applying(plan)
        XCTAssertEqual(frame(moved.diagram(from: "main"), "laptop").minY, frame(router.diagram(from: "main"), "laptop").minY + 10, accuracy: 1e-6)
        expect(moved.configuration.pairs["h:laptop:main"]?.alignment == "auto", "a moved seam follows the arrangement")
    }
    check("A chain moves together and its far seam lands as before") {
        let router = on(chain)
        guard let b = drag(router, "b", main: "m") else { return }
        let plan = router.plan(b, to: router.position(of: b) + 30)
        expect(plan.origins["b"] == CGPoint(x: 2000, y: 100 + Double(plan.shift)), "b moves along y only")
        expect(plan.origins["c"] == CGPoint(x: 3600, y: 300 + Double(plan.shift)), "c moves with it")
        func far(_ router: ScreenRouter) -> Double {
            router.links.first { $0.id == "h:b:c" }?.secondOrigin(calibration: .init(), branching: false) ?? .nan
        }
        XCTAssertEqual(far(router.applying(plan)), far(router), accuracy: 1e-9)
    }
    check("Stacked displays change x only") {
        let router = on(stack)
        if let bottom = drag(router, "bottom", main: "top") {
            let plan = router.plan(bottom, to: router.position(of: bottom) + 20)
            expect(plan.origins["bottom"]?.y == 900 && plan.origins["bottom"]?.x != 100, "got \(String(describing: plan.origins["bottom"]))")
            XCTAssertEqual(frame(router.applying(plan).diagram(from: "top"), "bottom").minX,
                           frame(router.diagram(from: "top"), "bottom").minX + 20, accuracy: 1e-6)
        }
        if let top = drag(router, "top", main: "bottom") {
            let plan = router.plan(top, to: router.position(of: top) - 15)
            expect(plan.origins["top"]?.y == 0 && plan.shift < 0, "got \(String(describing: plan.origins["top"]))")
            XCTAssertEqual(frame(router.applying(plan).diagram(from: "bottom"), "top").minX,
                           frame(router.diagram(from: "bottom"), "top").minX - 15, accuracy: 1e-6)
        }
    }
    check("Outside what the arrangement allows it stops at the boundary, with nothing left over") {
        let router = on(desk)
        guard let portrait = drag(router, "portrait", main: "main") else { return }
        let far = router.plan(portrait, to: 5000)
        expect(far.clamped && far.shift == 1528 && far.shortEdge, "got shift \(far.shift)")
        expect(abs(far.offset) < 1e-9, "no offset papers over the rest, got \(far.offset)")
        expect(router.plan(portrait, to: -5000).shift == -1528, "the other boundary")
    }
    check("Between two points it stays where it is, or takes the nearer one") {
        let router = on(desk)
        guard let portrait = drag(router, "portrait", main: "main") else { return }
        func reach(_ shift: Int) -> Double { router.reach(portrait, shift: shift) }
        for (target, shift) in [((reach(0) + reach(1)) / 2, 0), ((reach(-1) + reach(0)) / 2, 0), (reach(1), 1),
                                ((reach(1) + reach(2)) / 2, 1), ((reach(-2) + reach(-1)) / 2, -1)] {
            let plan = router.plan(portrait, to: target)
            expect(plan.shift == shift, "\(target) should give \(shift), got \(plan.shift)")
            expect(!plan.changesNothing, "\(target) is a real move")
        }
    }
    check("A drag leaves room for macOS to keep the seam instead of snapping to a corner") {
        for (screens, parent, child) in [(desk, "main", "portrait"), (stack, "top", "bottom")] {
            let router = on(screens)
            guard let found = drag(router, child, main: parent) else { return }
            for target in [-5000.0, 5000.0] {
                let plan = router.plan(found, to: target)
                let moved = router.applying(plan)
                let edge = moved.links.first { $0.id == found.link }
                expect(plan.shortEdge && plan.clamped, "the limit still allows a short seam")
                expect(edge.map { $0.sharedEnd - $0.sharedStart } == 8, "retain eight points on either end")
            }
        }
    }
    check("An existing four-point seam can grow but cannot be shortened further") {
        let router = on([main, node("s", 2048, 1148, 1080, 1920, 336, 597)])
        guard let narrow = drag(router, "s", main: "main") else { return }
        expect(narrow.range.upperBound == 0 && narrow.range.lowerBound < -4, "can slide back into range")
        expect(router.plan(narrow, to: 5000).changesNothing, "never reduce an already narrow overlap")
    }
    check("A seam that is already short can still be adjusted") {
        let router = on([node("m", 0, 0, 2000, 1000, 500, 250), node("s", 2000, 950, 1000, 800, 250, 200)])
        guard let short = drag(router, "s", main: "m") else { return }
        let plan = router.plan(short, to: router.position(of: short) - 5)
        expect(!plan.clamped && plan.shift < 0 && plan.shortEdge, "got shift \(plan.shift), short \(plan.shortEdge)")
    }
    check("Starting on a narrow seam never permits a second narrow seam at the far end") {
        // Both directions on either axis, including a child above its parent.
        for (x, y, direction) in [(2048, 1148, -1), (2048, -1916, 1), (2044, 1152, -1),
                                  (-1076, 1152, 1), (2044, -1920, -1), (-1076, -1920, 1)] {
            let router = on([main, node("s", Double(x), Double(y), 1080, 1920, 336, 597)])
            guard let narrow = drag(router, "s", main: "main") else { return }
            let plan = router.plan(narrow, to: Double(direction) * 5000)
            let edge = router.applying(plan).links.first
            expect(plan.clamped && edge.map { $0.sharedEnd - $0.sharedStart } == 8,
                   "at (\(x), \(y)) the opposite limit must retain eight points")
            expect(router.plan(narrow, to: Double(-direction) * 5000).changesNothing,
                   "do not shorten the original seam")
        }
    }
    check("A display with an invalid physical size cannot be arranged using the diagram fallback") {
        for size in [20.0, 4000.0, .infinity] {
            let bad = node("s", 2048, 0, 1080, 1920, 336, size)
            for correct in [true, false] {
                let router = on([main, bad], correct: correct)
                let seam = router.diagram(from: "main").seams.first
                expect(seam != nil && seam?.anchorFirst.y == seam?.anchorSecond.y, "placeholder stays at the shared midpoint")
                expect(refusal(router, "s", main: "main") == .invalidSize, "reject invalid child")
                expect(refusal(router, "main", main: "s") == .invalidSize, "reject invalid parent")
            }
        }
    }
    check("Dragging back to the exact starting point keeps a true snap without making a move") {
        let router = on(desk)
        guard let portrait = drag(router, "portrait", main: "main") else { return }
        let center = router.position(of: portrait)
        let back = router.plan(portrait, to: center, snapping: true)
        expect(back.snap == .center && back.changesNothing, "the centered label stays visible")
        expect(router.plan(portrait, to: center).snap == nil, "no label when snapping is off")
        let near = on(desk, pairs: [portrait.link: PairCalibration(offset: 1)])
        let unchanged = near.plan(portrait, to: near.position(of: portrait), snapping: true)
        expect(unchanged.snap == nil && unchanged.changesNothing, "never move an existing offset on a click")
    }
    check("An old offset is left alone until the display is moved") {
        let offset = on(desk, pairs: ["h:main:portrait": PairCalibration(offset: 12)])
        if let portrait = drag(offset, "portrait", main: "main") {
            let still = offset.plan(portrait, to: offset.position(of: portrait))
            expect(still.changesNothing && still.shift == 0 && still.origins.isEmpty, "a click writes nothing")
            let moved = offset.plan(portrait, to: offset.position(of: portrait) + 1)
            expect(!moved.changesNothing && abs(moved.offset) <= 0.16, "the old offset goes into the arrangement, left \(moved.offset)")
        }
        let top = on(desk, pairs: ["h:main:portrait": PairCalibration(alignment: "start", offset: 0)])
        if let portrait = drag(top, "portrait", main: "main") {
            XCTAssertEqual(top.position(of: portrait), 0, accuracy: 0.001)
            expect(top.plan(portrait, to: top.position(of: portrait)).changesNothing, "an old alignment mode is left alone too")
            let moved = top.applying(top.plan(portrait, to: 20))
            expect(moved.configuration.pairs["h:main:portrait"]?.alignment == "auto", "a moved seam follows the arrangement")
            XCTAssertEqual(moved.position(of: portrait), 20, accuracy: 1e-9)
        }
    }
    check("Snapping") {
        let router = on(desk)
        if let portrait = drag(router, "portrait", main: "main") {
            let top = router.plan(portrait, to: 2.2, snapping: true)
            expect(top.snap == .start, "tops level"); XCTAssertEqual(top.position, 0)
            let bottom = router.plan(portrait, to: -260, snapping: true)
            expect(bottom.snap == .end, "bottoms level"); XCTAssertEqual(bottom.position, -262)
            let free = router.plan(portrait, to: 2.2, snapping: false)
            expect(free.snap == nil, "no snapping unless asked"); XCTAssertEqual(free.position, 2.2)
        }
        let two = on(split)
        if let r1 = drag(two, "r1", main: "m") {
            // Bottoms level would be 175 mm, which the display below does not allow.
            let plan = two.plan(r1, to: r1.snapPosition(.end) + 1, snapping: true)
            expect(plan.clamped && plan.snap == nil && plan.shift == 98, "got shift \(plan.shift), snap \(String(describing: plan.snap))")
        }
    }
    check("Already there, it still says where it is") {
        let router = on(desk)
        guard let portrait = drag(router, "portrait", main: "main") else { return }
        // The portrait display is centered exactly.
        let centered = router.plan(portrait, to: -128.5, snapping: true)
        expect(centered.changesNothing && centered.snap == .center && centered.shift == 0 && centered.origins.isEmpty,
               "snapped back to the center it is at")
        let moved = router.applying(router.plan(portrait, to: 5000))
        guard let again = drag(moved, "portrait", main: "main") else { return }
        let pushed = moved.plan(again, to: 5000)
        expect(pushed.changesNothing && pushed.clamped, "at the boundary already, and says so")
    }
    check("The plan is the same with correction off") {
        let with = on(desk), without = on(desk, correct: false)
        guard let portrait = drag(with, "portrait", main: "main"), let same = drag(without, "portrait", main: "main") else { return }
        expect(portrait == same, "what can be dragged does not depend on correction")
        expect(with.plan(portrait, to: with.position(of: portrait) + 30) == without.plan(same, to: without.position(of: same) + 30),
               "nor does where it goes")
    }
    check("Preview lines are drawn from the candidate's own edge, not shifted twice") {
        let router = on(desk)
        guard let portrait = drag(router, "portrait", main: "main") else { return }
        let plan = router.plan(portrait, to: router.position(of: portrait) + 12.4)
        expect(plan.shift != 0, "the fixture's move takes whole points too, got \(plan.shift)")
        let moved = router.applying(plan)
        let global = moved.guides(from: "main")["portrait"] ?? [], local = moved.localGuides(from: "main")["portrait"] ?? []
        expect(local.count == 5 && global.count == 5, "five lines reach the portrait display, got \(local.count) of \(global.count)")
        for (mark, there) in zip(local, global) {
            expect(mark.index == there.index && mark.vertical == there.vertical, "the same line")
            expect((0..<1920).contains(mark.position), "line \(mark.index) is on the display: \(mark.position)")
            XCTAssertEqual(mark.position, there.position - (-384 + Double(plan.shift)), accuracy: 1e-9)
        }
        // Nothing moved: every display's lines from its own top edge.
        let before = router.guides(from: "main"), own = router.localGuides(from: "main")
        expect(Set(before.keys) == Set(own.keys) && !own.isEmpty, "the same displays have lines")
        for screen in desk {
            let there = before[screen.id] ?? [], here = own[screen.id] ?? []
            expect(there.count == here.count, "\(screen.id) keeps its lines")
            for (mark, global) in zip(here, there) {
                XCTAssertEqual(mark.position, global.position - (mark.vertical ? screen.bounds.minX : screen.bounds.minY), accuracy: 1e-9)
            }
        }
    }

    // MARK: Judging a write: journal, transaction, undo state, display-set signature

    func arranged(_ nodes: [ScreenNode], main: String) -> [ArrangedDisplay] {
        nodes.map { ArrangedDisplay(id: $0.id, bounds: $0.bounds, main: $0.id == main, mode: "m") }.sorted { $0.id < $1.id }
    }
    /// The displays with some of them at other origins.
    func placed(_ displays: [ArrangedDisplay], _ origins: [String: CGPoint]) -> [ArrangedDisplay] {
        displays.map { display in
            var moved = display
            if let origin = origins[display.id] { moved.bounds.origin = origin }
            return moved
        }
    }
    /// What was read back, as the router sees it: the fixture's sizes, the bounds read.
    func nodes(_ displays: [ArrangedDisplay], like fixture: [ScreenNode]) -> [ScreenNode] {
        displays.compactMap { display in
            fixture.first { $0.id == display.id }.map { ScreenNode(id: display.id, bounds: display.bounds, size: $0.size) }
        }
    }
    let deskRouter = on(desk)
    let deskNow = arranged(desk, main: "main")
    guard let deskPortrait = drag(deskRouter, "portrait", main: "main") else { return count }
    let deskPlan = deskRouter.plan(deskPortrait, to: deskRouter.position(of: deskPortrait) + 30)
    let deskJournal = ArrangementJournal(baseline: deskNow, planned: deskPlan.origins,
                                         seam: .init(link: "h:main:portrait", origin: deskPlan.seamOrigin))
    let apart = placed(deskNow, ["portrait": CGPoint(x: 2048, y: 3000)])
    /// A transaction over a fake that starts at the desk.
    func makeTransaction(_ journal: ArrangementJournal = deskJournal) -> (ArrangementTransaction, FakeArranger) {
        let fake = FakeArranger(deskNow)
        return (ArrangementTransaction(journal: journal, arranger: fake), fake)
    }
    /// The answers of this many polls.
    func polls(_ transaction: ArrangementTransaction, _ times: Int) -> [ArrangementResult?] {
        (0..<times).map { _ in transaction.poll() }
    }
    func nils(_ times: Int) -> [ArrangementResult?] { Array(repeating: nil, count: times) }

    check("A write that lands as asked stores the remainder") {
        let (transaction, fake) = makeTransaction()
        expect(transaction.begin(), "the arrangement is the one planned for")
        expect(polls(transaction, 3) == [nil, nil, .applied], "three equal reads settle it")
        expect(fake.writes.count == 1, "one write, got \(fake.writes.count)")
        let completed = deskJournal.completing(BridgeConfiguration(), screens: nodes(fake.read(), like: desk))
        XCTAssertEqual(completed.pairs["h:main:portrait"]?.offset ?? .nan, deskPlan.offset, accuracy: 1e-9)
    }
    check("A nudge by the system is absorbed, the display stays where the picture has it") {
        let (transaction, fake) = makeTransaction()
        fake.react = { origins, displays in
            var nudged = origins
            nudged["portrait"]?.y += 1
            nudged["laptop"] = CGPoint(x: -1512, y: 86)
            return [placed(displays, nudged)]
        }
        expect(transaction.begin(), "begins")
        expect(polls(transaction, 3).last == .applied, "a point off is still what was asked")
        let screens = nodes(fake.read(), like: desk)
        let router = ScreenRouter(screens: screens, configuration: deskJournal.completing(BridgeConfiguration(), screens: screens))
        guard let portrait = drag(router, "portrait", main: "main") else { return }
        XCTAssertEqual(router.position(of: portrait), deskPlan.position, accuracy: 1e-9)
    }
    check("Displays still moving are waited for") {
        let (transaction, fake) = makeTransaction()
        fake.react = { origins, displays in
            let midway = placed(displays, ["portrait": CGPoint(x: 2048, y: -380)])
            return [displays, midway, midway, placed(displays, origins)]
        }
        expect(transaction.begin(), "begins")
        expect(polls(transaction, 6) == nils(5) + [.applied], "not judged while it moves")
        expect(fake.writes.count == 1, "one write")
    }
    check("A refusal changes nothing") {
        let (refusing, fake) = makeTransaction()
        fake.refused = [1]
        expect(!refusing.begin() && fake.read() == deskNow, "the system said no")
        let (ignored, idle) = makeTransaction()
        idle.react = { _, displays in [displays] }
        expect(ignored.begin(), "accepted")
        expect(polls(ignored, 10) == nils(9) + [.refused], "given time to start before it counts as a refusal")
    }
    check("Elsewhere but whole: shown as it is, nothing stored") {
        let (transaction, fake) = makeTransaction()
        fake.react = { origins, displays in
            var elsewhere = origins
            elsewhere["portrait"]?.y += 50
            return [placed(displays, elsewhere)]
        }
        expect(transaction.begin(), "begins")
        expect(polls(transaction, 3).last == .different, "beside the main display, but not where asked")
    }
    check("A new valid topology just before rollback is preserved") {
        let (transaction, fake) = makeTransaction()
        let below = placed(deskNow, ["portrait": CGPoint(x: 0, y: 1152)])
        fake.react = { _, _ in [apart, apart, apart, below] }
        expect(transaction.begin(), "begins")
        expect(polls(transaction, 3).last == .external, "the new arrangement connects all displays")
        expect(fake.writes.count == 1, "do not overwrite the new arrangement")
    }
    check("A result that leaves displays apart is rolled back once") {
        let (transaction, fake) = makeTransaction()
        fake.react = { origins, displays in [fake.writes.count == 1 ? apart : placed(displays, origins)] }
        expect(transaction.begin(), "begins")
        expect(polls(transaction, 6) == nils(5) + [.rolledBack], "put back and checked again")
        expect(fake.writes.count == 2, "one rollback, got \(fake.writes.count) writes")
        expect(fake.writes.last == ["laptop": CGPoint(x: -1512, y: 85), "portrait": CGPoint(x: 2048, y: -384)], "back to the baseline")

        let (stuck, stubborn) = makeTransaction()
        stubborn.react = { _, _ in [apart] }
        expect(stuck.begin(), "begins")
        expect(polls(stuck, 13) == nils(12) + [.broken], "the rollback is given time before it counts as failed")
        expect(stubborn.writes.count == 2, "never a third write")
    }
    check("A slow rollback is waited for") {
        let (transaction, fake) = makeTransaction()
        fake.react = { origins, displays in
            fake.writes.count == 1 ? [apart] : Array(repeating: apart, count: 5) + [placed(displays, origins)]
        }
        expect(transaction.begin(), "begins")
        expect(polls(transaction, 11) == nils(10) + [.rolledBack], "three reads apart, five more, then three at the baseline")
    }
    check("A refused rollback is broken at once") {
        let (transaction, fake) = makeTransaction()
        fake.react = { _, _ in [apart] }
        fake.refused = [2]
        expect(transaction.begin(), "begins")
        expect(polls(transaction, 3) == [nil, nil, .broken], "nothing more to try")
        expect(fake.writes.count == 2, "the rollback was asked for once")
    }
    check("Out of patience during a rollback, it is judged against the baseline") {
        var changed = deskNow
        changed[0].mode = "other"
        for (after, result) in [(deskNow, ArrangementResult.rolledBack), (apart, .broken), (changed, .broken)] {
            let (transaction, fake) = makeTransaction()
            fake.react = { _, _ in [fake.writes.count == 1 ? apart : after] }
            expect(transaction.begin(), "begins")
            expect(polls(transaction, 3) == nils(3), "the rollback has been written")
            expect(transaction.finish() == result, "expected \(result)")
            expect(fake.writes.count == 2, "finishing writes nothing")
        }
    }
    check("Only whole, reachable origins away from the main display's own go to the system") {
        let whole = ArrangementOrigins.whole(["portrait": CGPoint(x: 2048, y: -357.4), "laptop": CGPoint(x: -1512.5, y: 446)])
        expect(whole?["portrait"]?.x == 2048 && whole?["portrait"]?.y == -357, "rounded to whole points, got \(String(describing: whole?["portrait"]))")
        expect(whole?["laptop"]?.x == -1513 && whole?["laptop"]?.y == 446, "got \(String(describing: whole?["laptop"]))")
        expect(ArrangementOrigins.whole([:])?.isEmpty == true, "nothing asked, nothing refused")
        for (bad, why) in [(CGPoint(x: Double.nan, y: 0), "not a number"), (CGPoint(x: 0, y: Double.infinity), "infinite"),
                           (CGPoint(x: 1e9, y: 0), "out of reach"), (CGPoint(x: 0, y: -1e9), "out of reach upwards"),
                           (CGPoint(x: 0, y: 0), "the main display's own place"),
                           (CGPoint(x: 0.4, y: -0.4), "rounds to the main display's own place")] {
            expect(ArrangementOrigins.whole(["portrait": CGPoint(x: 2048, y: -357), "laptop": bad]) == nil, why)
        }
    }
    check("Out of patience, a write that never settles is judged as it stands") {
        let (transaction, fake) = makeTransaction()
        let here = placed(deskNow, ["portrait": CGPoint(x: 2048, y: -380)]), there = placed(deskNow, ["portrait": CGPoint(x: 2048, y: -379)])
        fake.react = { _, _ in (0..<60).map { $0 % 2 == 0 ? here : there } }
        expect(transaction.begin(), "begins")
        expect(polls(transaction, 40) == nils(39) + [.different], "forty polls, then an answer without a settled arrangement")
        expect(fake.writes.count == 1, "judging writes nothing")
    }
    check("Out of patience with displays left apart, they are still put back") {
        let (transaction, fake) = makeTransaction()
        let far = placed(deskNow, ["portrait": CGPoint(x: 2048, y: 3001)])
        // Never two reads alike, and never whole: no settled answer comes.
        fake.react = { origins, displays in
            fake.writes.count == 1 ? (0..<60).map { $0 % 2 == 0 ? apart : far } : [placed(displays, origins)]
        }
        expect(transaction.begin(), "begins")
        expect(polls(transaction, 43) == nils(42) + [.rolledBack], "rolled back when patience ends, then three reads at the baseline")
        expect(fake.writes.count == 2, "one rollback, got \(fake.writes.count) writes")
    }
    check("A rollback gets as long as the write had") {
        let (transaction, fake) = makeTransaction()
        let here = placed(deskNow, ["portrait": CGPoint(x: 2048, y: -380)]), there = placed(deskNow, ["portrait": CGPoint(x: 2048, y: -379)])
        fake.react = { origins, displays in
            fake.writes.count == 1 ? (0..<34).map { $0 % 2 == 0 ? here : there } + [apart]
                                   : (0..<10).map { $0 % 2 == 0 ? here : there } + [placed(displays, origins)]
        }
        expect(transaction.begin(), "begins")
        // Apart at poll 37, three polls before the write's patience ends; the rollback
        // then needs thirteen more.
        expect(polls(transaction, 50) == nils(49) + [.rolledBack], "the rollback is not cut short by the time the write took")
        expect(fake.writes.count == 2, "one rollback")
    }
    check("Displays that changed while a write settles are left as they are") {
        var mode = placed(deskNow, deskPlan.origins); mode[0].mode = "other"
        var mirrored = apart; mirrored[0].mirrored = true
        for (after, why) in [(apart.filter { $0.id != "laptop" }, "a display was unplugged"), (mode, "a mode changed"),
                             (mirrored, "mirroring began")] {
            let (transaction, fake) = makeTransaction()
            fake.react = { _, _ in [after] }
            expect(transaction.begin(), "begins")
            expect(polls(transaction, 3) == [nil, nil, .broken], "\(why): not what was planned for")
            expect(fake.writes.count == 1, "\(why): nothing is written over it, got \(fake.writes.count) writes")
        }
    }
    check("A display left of or above the main one lands where the picture has it") {
        // Each is its seam's first display: the seam's own numbers run the other way.
        for (fixture, screen, main, link, by) in [(desk, "laptop", "main", "h:laptop:main", 10.0), (stack, "top", "bottom", "v:top:bottom", -15.0)] {
            let router = on(fixture)
            guard let found = drag(router, screen, main: main) else { continue }
            let plan = router.plan(found, to: router.position(of: found) + by)
            expect(found.link == link && plan.shift != 0, "\(screen) moves whole points along \(found.link), got \(plan.shift)")
            let fake = FakeArranger(arranged(fixture, main: main))
            let journal = ArrangementJournal(baseline: fake.read(), planned: plan.origins, seam: .init(link: found.link, origin: plan.seamOrigin))
            let transaction = ArrangementTransaction(journal: journal, arranger: fake)
            expect(transaction.begin() && polls(transaction, 3).last == .applied, "\(screen): written and landed")
            let screens = nodes(fake.read(), like: fixture)
            let landed = ScreenRouter(screens: screens, configuration: journal.completing(BridgeConfiguration(), screens: screens))
            guard let again = drag(landed, screen, main: main) else { continue }
            XCTAssertEqual(landed.position(of: again), plan.position, accuracy: 1e-9)
            XCTAssertEqual(landed.position(of: again), router.position(of: found) + by, accuracy: 1e-9)
        }
    }
    check("Preview lines on a stacked display are measured from its left edge") {
        let router = on(stack)
        guard let bottom = drag(router, "bottom", main: "top") else { return }
        let plan = router.plan(bottom, to: router.position(of: bottom) + 20)
        expect(plan.shift != 0, "the move takes whole points, got \(plan.shift)")
        let moved = router.applying(plan)
        let global = moved.guides(from: "top")["bottom"] ?? [], local = moved.localGuides(from: "top")["bottom"] ?? []
        expect(local.count == global.count && !local.isEmpty, "the lines reach the display below, got \(local.count) of \(global.count)")
        for (mark, there) in zip(local, global) {
            expect(mark.vertical, "lines across a horizontal seam stand upright")
            expect((0..<1400).contains(mark.position), "line \(mark.index) is on the display: \(mark.position)")
            XCTAssertEqual(mark.position, there.position - (100 + Double(plan.shift)), accuracy: 1e-9)
        }
    }
    check("A plan made for another arrangement is not written") {
        let fake = FakeArranger(placed(deskNow, ["portrait": CGPoint(x: 2048, y: -374)]))
        let transaction = ArrangementTransaction(journal: deskJournal, arranger: fake)
        expect(!transaction.begin() && fake.writes.isEmpty, "the arrangement changed under the plan")
    }
    check("After a crash the journal decides without writing") {
        let landed = placed(deskNow, deskPlan.origins)
        expect(deskJournal.outcome(after: landed) == .applied, "the write had landed")
        let completed = deskJournal.completing(BridgeConfiguration(), screens: nodes(landed, like: desk))
        XCTAssertEqual(completed.pairs["h:main:portrait"]?.offset ?? .nan, deskPlan.offset, accuracy: 1e-9)
        expect(deskJournal.outcome(after: deskNow) == .refused, "it had not")
        var elsewhere = deskPlan.origins
        elsewhere["portrait"]?.y += 50
        expect(deskJournal.outcome(after: placed(deskNow, elsewhere)) == .different, "someone moved it since")
        expect(deskJournal.outcome(after: deskNow.filter { $0.id != "laptop" }) == .broken, "a display is gone")
        expect(deskJournal.outcome(after: placed(deskNow, ["portrait": CGPoint(x: 1000, y: 0)])) == .broken, "displays on top of each other")
        // A restore to an arrangement with other seams, read back untouched.
        let restore = ArrangementJournal(baseline: deskNow, planned: ["portrait": CGPoint(x: 2048, y: 3000)])
        expect(restore.outcome(after: deskNow) == .refused, "nothing happened: a refusal, not damage")
    }
    check("An offset-only change needs no write") {
        let journal = ArrangementJournal(baseline: deskNow, planned: ["portrait": CGPoint(x: 2048, y: -384)],
                                         seam: .init(link: "h:main:portrait", origin: -130.9))
        let (transaction, fake) = makeTransaction(journal)
        expect(!journal.moves && transaction.begin() && fake.writes.isEmpty, "nothing to tell the system")
        expect(polls(transaction, 3).last == .applied, "and it counts as done")
    }
    check("Undo goes back to the snapshot, calibration included") {
        let moved = placed(deskNow, ["portrait": CGPoint(x: 2048, y: -344), "laptop": CGPoint(x: -1512, y: 100)])
        var snapshot = ArrangementSnapshot(displays: deskNow, calibrations: Calibrations(links: ["h:main:portrait"], pairs: [:]))
        let journal = snapshot.journal(from: moved)
        expect(journal.baseline == moved, "judged against what is there now")
        expect(journal.planned == ["laptop": CGPoint(x: -1512, y: 85), "portrait": CGPoint(x: 2048, y: -384)], "every display but the main one goes back")
        var config = BridgeConfiguration()
        config.pairs["h:main:portrait"] = PairCalibration(offset: 0.1)
        config.pairs["h:laptop:main"] = PairCalibration(offset: 3)
        let cleared = journal.completing(config, screens: desk)
        expect(cleared.pairs["h:main:portrait"] == nil, "a seam that had no calibration has none again")
        expect(cleared.pairs["h:laptop:main"] == PairCalibration(offset: 3), "other seams are left alone")
        snapshot.calibrations.pairs["h:main:portrait"] = PairCalibration(offset: 12)
        expect(snapshot.journal(from: moved).completing(config, screens: desk).pairs["h:main:portrait"] == PairCalibration(offset: 12),
               "a calibration it had comes back")
    }
    func snapshot(_ displays: [ArrangedDisplay], _ pairs: [String: PairCalibration] = [:]) -> ArrangementSnapshot {
        ArrangementSnapshot(displays: displays, calibrations: Calibrations(links: ["h:laptop:main", "h:main:portrait"], pairs: pairs))
    }
    check("Undo keeps one snapshot per step and drops the chain on external changes") {
        var undo = ArrangementUndo()
        let start = snapshot(deskNow)
        let moved = snapshot(placed(deskNow, deskPlan.origins))
        let fine = snapshot(moved.displays, ["h:main:portrait": PairCalibration(offset: 0.05)])
        undo.record(from: start, to: moved)
        undo.record(from: moved, to: fine)
        expect(undo.openingTarget(for: fine) == start, "restore includes every step")
        expect(undo.target(for: fine) == moved, "the latest adjustment comes off first")
        undo.didUndo(to: moved)
        expect(undo.target(for: moved) == start, "the previous step is still there")
        var outside = deskPlan.origins
        outside["portrait"]?.y += 1
        let changed = snapshot(placed(deskNow, outside))
        expect(undo.target(for: changed) == nil, "never overwrite an external change")
        undo.invalidateIfChanged(changed)
        expect(undo.target(for: moved) == nil, "old steps cannot reappear")
    }
    check("No-ops add no history, but moving back by hand is a step") {
        var undo = ArrangementUndo()
        let start = snapshot(deskNow)
        let moved = snapshot(placed(deskNow, deskPlan.origins))
        undo.record(from: start, to: start)
        expect(undo.target(for: start) == nil, "no move")
        undo.record(from: start, to: moved)
        undo.record(from: moved, to: start)
        expect(undo.openingTarget(for: start) == nil, "already at the opening layout")
        expect(undo.target(for: start) == moved, "undo the last manual move")
        undo.didUndo(to: moved)
        undo.didUndo(to: start)
        expect(undo.target(for: start) == nil, "nothing left")
    }
    check("No calibration and an automatic one without offset are the same") {
        let plain = snapshot(deskNow)
        expect(plain.same(as: snapshot(deskNow, ["h:main:portrait": PairCalibration()])), "an automatic pair without offset says nothing")
        expect(plain.same(as: snapshot(deskNow, ["h:main:portrait": PairCalibration(offset: 1e-12)])), "rounding dust")
        expect(!plain.same(as: snapshot(deskNow, ["h:main:portrait": PairCalibration(offset: 0.5)])), "an offset")
        expect(!plain.same(as: snapshot(deskNow, ["h:main:portrait": PairCalibration(alignment: "start")])), "an old alignment mode")
        expect(!plain.same(as: snapshot(placed(deskNow, ["portrait": CGPoint(x: 2048, y: -383)]))), "a display a point away")
    }
    check("A snapshot fits only the same displays in the same modes") {
        let kept = snapshot(deskNow)
        expect(kept.restorable(onto: placed(deskNow, deskPlan.origins)), "moved displays can be put back")
        var mode = deskNow; mode[0].mode = "other"
        var mirrored = deskNow; mirrored[0].mirrored = true
        let otherMain = deskNow.map { ArrangedDisplay(id: $0.id, bounds: $0.bounds, main: $0.id == "portrait", mode: $0.mode) }
        for (changed, why) in [(mode, "a mode changed"), (deskNow.filter { $0.id != "laptop" }, "a display is gone"),
                               (otherMain, "another main display"), (mirrored, "mirroring")] {
            expect(!kept.restorable(onto: changed), why)
        }
        expect(!snapshot(mirrored).restorable(onto: deskNow), "a snapshot taken while mirroring")
    }
    check("A display set is told apart by its displays, modes and main display") {
        let signature = ArrangementSet.signature(deskNow)
        expect(!signature.isEmpty, "three displays make a set")
        expect(ArrangementSet.signature(Array(deskNow.reversed())) == signature, "in any order")
        expect(ArrangementSet.signature(placed(deskNow, deskPlan.origins)) == signature, "wherever they are")
        var mode = deskNow; mode[0].mode = "other"
        expect(ArrangementSet.signature(mode) != signature, "another mode is another set")
        let otherMain = deskNow.map { ArrangedDisplay(id: $0.id, bounds: $0.bounds, main: $0.id == "portrait", mode: $0.mode) }
        expect(ArrangementSet.signature(otherMain) != signature, "another main display is another set")
        var mirrored = deskNow; mirrored[0].mirrored = true
        expect(ArrangementSet.signature([deskNow[0]]).isEmpty && ArrangementSet.signature(mirrored).isEmpty, "one display, or mirroring: no set")
    }
    return count
}

/// Stands in for the system: accepts or refuses a write, and shows whatever a check
/// tells it to on the reads that follow.
final class FakeArranger: DisplayArranger {
    var displays: [ArrangedDisplay]
    /// Which calls of `write`, counted from 1, it refuses.
    var refused: Set<Int> = []
    /// Every call of `write`.
    var writes: [[String: CGPoint]] = []
    /// The arrangements successive reads return after an accepted write, the last one
    /// repeating. Unless set: the origins as asked.
    var react: ([String: CGPoint], [ArrangedDisplay]) -> [[ArrangedDisplay]] = { origins, displays in
        [displays.map { display in
            var moved = display
            if let origin = origins[display.id] { moved.bounds.origin = origin }
            return moved
        }]
    }
    private var coming: [[ArrangedDisplay]] = []
    init(_ displays: [ArrangedDisplay]) { self.displays = displays }
    func read() -> [ArrangedDisplay] {
        if let next = coming.first {
            displays = next
            if coming.count > 1 { coming.removeFirst() }
        }
        return displays.sorted { $0.id < $1.id }
    }
    func write(_ origins: [String: CGPoint]) -> Bool {
        writes.append(origins)
        guard !refused.contains(writes.count) else { return false }
        coming = react(origins, displays)
        return true
    }
}

import Foundation
import BridgeCore

func runDisplayChecks() -> Int {
    var count = 0
    func check(_ name: String, _ body: () -> Void) {
        count += 1
        let before = failures
        body()
        print("\(failures == before ? "PASS" : "FAIL"): \(name)")
    }
    // Build only the fields the parser reads. Hardware captures can include
    // both a binary serial number and a separate serial text descriptor.
    func displayBlock(identity: [UInt8], timing: Int, image: [UInt8]) -> [UInt8] {
        var block = [UInt8](repeating: 0, count: 128)
        block[0..<8] = [0, 255, 255, 255, 255, 255, 255, 0]
        block.replaceSubrange(8..<16, with: identity)
        block[timing] = 1  // A nonzero pixel clock marks a detailed timing.
        block.replaceSubrange((timing + 12)..<(timing + 15), with: image)
        block[127] = 0 &- block.dropLast().reduce(0, &+)
        return block
    }

    // The vendor is big-endian. The product and serial are little-endian.
    let first = displayBlock(identity: [0x12, 0x34, 0x21, 0x43, 0x78, 0x56, 0x34, 0x12],
                             timing: 54, image: [0x53, 0x4F, 0x21])
    let second = displayBlock(identity: [0x56, 0x78, 0x57, 0x13, 0xEF, 0xCD, 0xAB, 0x89],
                              timing: 72, image: [0x55, 0x50, 0x21])
    check("EDID gives vendor, model, serial and the millimeter image size") {
        guard let a = EDIDInfo.parse(first), let b = EDIDInfo.parse(second) else { return XCTFail("Not parsed") }
        if a.vendor != 0x1234 || a.product != 0x4321 || a.serial != 0x12345678 { XCTFail("First identity") }
        if b.vendor != 0x5678 || b.product != 0x1357 || b.serial != 0x89ABCDEF { XCTFail("Second identity") }
        if a.size != PhysicalSize(width: 595, height: 335) { XCTFail("First timing size") }
        if b.size != PhysicalSize(width: 597, height: 336) { XCTFail("Size after a non-timing descriptor") }
    }
    check("EDID size follows a portrait display and is refused when its shape disagrees with the pixels") {
        guard let d = EDIDInfo.parse(second) else { return XCTFail("Not parsed") }
        XCTAssertEqual(d.size(forPixelWidth: 1080, height: 1920)?.width ?? 0, 336)
        XCTAssertEqual(d.size(forPixelWidth: 1080, height: 1920)?.height ?? 0, 597)
        XCTAssertEqual(d.size(forPixelWidth: 1920, height: 1080)?.width ?? 0, 597)
        if d.size(forPixelWidth: 1920, height: 1200) != nil { XCTFail("16:10 pixels must not take a 16:9 size") }
        if EDIDInfo.parse(Array(second.prefix(100))) != nil || EDIDInfo.parse([UInt8](repeating: 0, count: 128)) != nil {
            XCTFail("Short or headerless data must not parse")
        }
    }
    check("Guides map both ways: a row on the second display lands back on the same first-display row") {
        let main = ScreenNode(id: "main", bounds: CGRect(x: 0, y: 0, width: 2048, height: 1152),
                              size: PhysicalSize(width: 597, height: 336))
        let left = ScreenNode(id: "left", bounds: CGRect(x: -1512, y: 200, width: 1512, height: 982),
                              size: PhysicalSize(width: 301, height: 196))
        var config = BridgeConfiguration(); config.correctCursor = true
        for correct in [true, false] {
            config.correctCursor = correct
            let router = ScreenRouter(screens: [left, main], configuration: config)
            guard let link = router.links.first, link.first.id == "left" else { return XCTFail("No left link") }
            for y in [400.0, 576, 900] {
                // Every one of these main-display rows lies within the left display's extent,
                // by points and physically (row 300 does not once sizes are applied).
                guard let there = router.counterpart(of: y, on: link, from: "main") else { XCTFail("Row \(y) has no landing"); continue }
                XCTAssertEqual(router.counterpart(of: there, on: link, from: "left") ?? .nan, y, accuracy: 0.5)
                // A return crossing from that row lands on the guide's main-display row.
                if correct, case .move(let landed) = router.cross(previous: CGPoint(x: 1, y: y), proposed: CGPoint(x: -2, y: y),
                                                                 delta: CGPoint(x: -3, y: 0)) {
                    XCTAssertEqual(landed.y, there, accuracy: 1)
                }
            }
        }
    }
    check("Guides run from the main display across both neighbors; marks beyond a short neighbor are left out") {
        let main = ScreenNode(id: "main", bounds: CGRect(x: 0, y: 0, width: 2048, height: 1152),
                              size: PhysicalSize(width: 597, height: 336))
        let left = ScreenNode(id: "left", bounds: CGRect(x: -1512, y: 100, width: 1512, height: 982),
                              size: PhysicalSize(width: 301, height: 196))
        let right = ScreenNode(id: "right", bounds: CGRect(x: 2048, y: -384, width: 1080, height: 1920),
                               size: PhysicalSize(width: 336, height: 597))
        var config = BridgeConfiguration(); config.correctCursor = true
        let router = ScreenRouter(screens: [left, main, right], configuration: config)
        let marks = router.guides(from: "main", count: 5)
        if marks["main"]?.count != 5 || marks["right"]?.count != 5 { XCTFail("Main and the taller neighbor carry all five") }
        guard let short = marks["left"], (2...4).contains(short.count) else { return XCTFail("Short neighbor: \(marks["left"] ?? [])") }
        // Every mark on a neighbor is where a crossing from that main-display row lands.
        for mark in marks["right"] ?? [] {
            let row = marks["main"]![mark.index].position
            guard case .move(let landed) = router.cross(previous: CGPoint(x: 2046, y: row), proposed: CGPoint(x: 2050, y: row),
                                                        delta: CGPoint(x: 4, y: 0)) else { return XCTFail("No crossing at \(row)") }
            XCTAssertEqual(landed.y, mark.position, accuracy: 1)
        }
        if marks.values.joined().contains(where: { $0.vertical }) { XCTFail("Side neighbors only need rows") }
    }
    check("Area values typed into a field are clamped to their range") {
        XCTAssertEqual(BridgeConfiguration.clamped(1e20, to: 1...48, fallback: 4), 48)
        XCTAssertEqual(BridgeConfiguration.clamped(-5, to: 0...200, fallback: 48), 0)
        XCTAssertEqual(BridgeConfiguration.clamped(.nan, to: 1...48, fallback: 4), 4)
        XCTAssertEqual(BridgeConfiguration.clamped(.infinity, to: 1...48, fallback: 4), 4)
        XCTAssertEqual(BridgeConfiguration.clamped(12.4, to: 1...48, fallback: 4), 12)
    }
    check("An EDID matches a display by serial; a different serial never matches") {
        func edid(_ serial: UInt32) -> EDIDInfo {
            var raw = second
            raw[12] = UInt8(serial & 0xFF); raw[13] = UInt8(serial >> 8 & 0xFF)
            raw[14] = UInt8(serial >> 16 & 0xFF); raw[15] = UInt8(serial >> 24 & 0xFF)
            return EDIDInfo.parse(raw)!
        }
        let v: UInt32 = 0x5678, p: UInt32 = 0x1357
        if EDIDInfo.match(vendor: v, product: p, serial: 22, in: [edid(11)]) != nil { XCTFail("Different serials matched") }
        if EDIDInfo.match(vendor: v, product: p, serial: 0, in: [edid(11)])?.serial != 11 { XCTFail("Unreported serial, one candidate") }
        if EDIDInfo.match(vendor: v, product: p, serial: 22, in: [edid(0)])?.serial != 0 { XCTFail("EDID without serial, one candidate") }
        if EDIDInfo.match(vendor: v, product: p, serial: 22, in: [edid(11), edid(22)])?.serial != 22 { XCTFail("Equal serial") }
        if EDIDInfo.match(vendor: v, product: p, serial: 0, in: [edid(11), edid(22)]) != nil { XCTFail("Ambiguous model matched") }
        if EDIDInfo.match(vendor: v, product: 1, serial: 11, in: [edid(11)]) != nil { XCTFail("Another model matched") }
    }
    check("Modifier labels show a combination of keys") {
        if HotCornerTarget.modifierLabel(0) != "" { XCTFail("None") }
        if HotCornerTarget.modifierLabel(1 << 20) != "⌘" { XCTFail("Command") }
        if HotCornerTarget.modifierLabel((1 << 20) | (1 << 19)) != "⌥⌘" { XCTFail("Option-Command") }
        if HotCornerTarget.modifierLabel((1 << 17) | (1 << 18) | (1 << 19) | (1 << 20)) != "⌃⌥⇧⌘" { XCTFail("All four") }
    }
    check("A screen size can be given as its diagonal in inches") {
        guard let landscape = PhysicalSize(diagonalInches: 27, pixelWidth: 5120, pixelHeight: 2880) else { return XCTFail("27 inch") }
        XCTAssertEqual(landscape.width, 597.7, accuracy: 0.1)
        XCTAssertEqual(landscape.height, 336.2, accuracy: 0.1)
        if landscape.landscape != true { XCTFail("Landscape not recorded") }
        guard let portrait = PhysicalSize(diagonalInches: 27, pixelWidth: 2160, pixelHeight: 3840) else { return XCTFail("Portrait") }
        XCTAssertEqual(portrait.width, 336.2, accuracy: 0.1)
        XCTAssertEqual(portrait.height, 597.7, accuracy: 0.1)
        if portrait.landscape != false { XCTFail("Portrait not recorded") }
        guard let square = PhysicalSize(diagonalInches: 20, pixelWidth: 1000, pixelHeight: 1000) else { return XCTFail("Square display") }
        if square.landscape != nil { XCTFail("Square has no orientation") }
        XCTAssertEqual(square.width, square.height, accuracy: 0.001)
        for bad in [0.0, -1, 1e9, .nan, .infinity, 2.9] {
            if PhysicalSize(diagonalInches: bad, pixelWidth: 5120, pixelHeight: 2880) != nil { XCTFail("Accepted \(bad) inches") }
        }
        if PhysicalSize(diagonalInches: 27, pixelWidth: 0, pixelHeight: 2880) != nil { XCTFail("Accepted zero pixels") }
        XCTAssertEqual(PhysicalSize(width: 595, height: 335).diagonalInches, 26.88, accuracy: 0.01)
    }
    func screen(_ id: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, mm: Double) -> ScreenNode {
        ScreenNode(id: id, bounds: CGRect(x: x, y: y, width: w, height: h), size: PhysicalSize(width: mm * w / h, height: mm))
    }
    check("Two neighbors on one edge: a guide continues only where the pointer would go") {
        let tall = screen("tall", 0, 0, 1000, 1000, mm: 300)
        let upper = screen("upper", 1000, 0, 800, 500, mm: 300)
        let lower = screen("lower", 1000, 500, 800, 500, mm: 150)
        var config = BridgeConfiguration(); config.correctCursor = true
        config.pairs[ScreenLink.key("tall", "upper", vertical: false)] = PairCalibration(alignment: "start")
        let router = ScreenRouter(screens: [tall, upper, lower], configuration: config)
        // The row at y = 667 has a physical counterpart on the upper display (y = 333),
        // but a pointer crossing there enters the lower one.
        guard let link = router.links.first(where: { $0.second.id == "upper" }) else { return XCTFail("No link") }
        XCTAssertEqual(router.counterpart(of: 1000 * 4 / 6, on: link) ?? .nan, 333.3, accuracy: 0.1)
        let marks = router.guides(from: "tall")
        // The upper and lower displays are stacked, so that seam has columns of its own;
        // these are the rows that start on the tall display.
        func rows(_ id: String) -> [GuideMark] { (marks[id] ?? []).filter { !$0.secondary } }
        if rows("upper").contains(where: { $0.index == 3 }) { XCTFail("Row 4 drawn on the upper display") }
        if !rows("lower").contains(where: { $0.index == 3 }) { XCTFail("Row 4 missing on the lower display") }
        if rows("upper").map(\.index).sorted() != [0, 1] { XCTFail("Upper rows: \(rows("upper"))") }
        if rows("lower").first?.seam != ScreenLink.key("tall", "lower", vertical: false)
            || rows("lower").first?.source != "tall" { XCTFail("Mark does not name its seam and source") }
        if marks["tall"]?.contains(where: { $0.seam != nil || $0.source != "tall" || $0.secondary }) != false { XCTFail("Origin marks") }
        let stacked = ScreenLink.key("upper", "lower", vertical: true)
        // The lower display is physically half as wide, so three of the five columns reach it.
        if (marks["lower"] ?? []).filter({ $0.group == stacked && $0.vertical }).count != 3 { XCTFail("Stacked seam columns") }
    }
    check("A seam the main display's lines cannot reach gets lines of its own") {
        let main = screen("main", 0, 0, 2048, 1152, mm: 335)
        let b = screen("b", 2048, 0, 1080, 1152, mm: 335)
        let c = screen("c", 2048, 1152, 1080, 800, mm: 230)
        let seam = ScreenLink.key("b", "c", vertical: true)
        for correct in [false, true] {
            var config = BridgeConfiguration(); config.correctCursor = correct
            let marks = ScreenRouter(screens: [main, b, c], configuration: config).guides(from: "main")
            guard let below = marks["c"], below.count >= 3 else { return XCTFail("No lines below: \(marks["c"] ?? [])") }
            if below.contains(where: { !$0.secondary || !$0.vertical || $0.seam != seam || $0.source != "b" || $0.group != seam }) {
                XCTFail("Lines below are not this seam's own columns: \(below)")
            }
            let own = (marks["b"] ?? []).filter { $0.group == seam }
            if own.count != 5 || own.contains(where: { !$0.secondary || $0.seam != nil }) { XCTFail("Seam lines on b: \(own)") }
            if (marks["b"] ?? []).filter({ !$0.secondary }).count != 5 { XCTFail("Main rows on b") }
        }
    }
    check("A short shared edge still gets lines, sampled where it can be crossed") {
        let main = screen("main", 0, 0, 2048, 1152, mm: 335)
        let low = screen("low", 2048, 1112, 1080, 1920, mm: 597)
        for correct in [false, true] {
            var config = BridgeConfiguration(); config.correctCursor = correct
            let marks = ScreenRouter(screens: [main, low], configuration: config).guides(from: "main")
            let there = marks["low"] ?? []
            if there.count < 3 { XCTFail("Short edge has \(there.count) lines (correction \(correct))") }
            let here = (marks["main"] ?? []).filter(\.secondary)
            if here.contains(where: { $0.position < 1112 || $0.position >= 1152 }) { XCTFail("Sampled outside the shared edge: \(here)") }
        }
    }
    check("A seam that is only narrowly crossable still gets lines, inside the part that crosses") {
        let a = screen("a", 0, 0, 1000, 1000, mm: 250), b = screen("b", 1000, 0, 1000, 1000, mm: 250)
        var config = BridgeConfiguration(); config.correctCursor = true
        let key = ScreenLink.key("a", "b", vertical: false)
        config.pairs[key] = PairCalibration(offset: 247.5)      // 2.5 mm, 10 pt, still cross
        let router = ScreenRouter(screens: [a, b], configuration: config)
        if router.validation != nil { XCTFail("Still overlapping: \(router.validation?.rawValue ?? "")") }
        let marks = router.guides(from: "a")
        let there = marks["b"] ?? []
        if there.count < 3 { XCTFail("Narrow seam has \(there.count) lines") }
        if (marks["a"] ?? []).filter(\.secondary).contains(where: { $0.position < 990 || $0.position >= 1000 }) {
            XCTFail("Sampled outside the 10 pt that cross")
        }
    }
    check("A value equal to what a field shows is not an edit") {
        if !BridgeConfiguration.sameAsShown(3100.25, 3100.2) || !BridgeConfiguration.sameAsShown(3100.25, 3100.3) {
            XCTFail("A value shown to one decimal read back as a change")
        }
        if BridgeConfiguration.sameAsShown(5, 5.1) || BridgeConfiguration.sameAsShown(0, -0.1) { XCTFail("A real 0.1 edit ignored") }
        if BridgeConfiguration.sameAsShown(5, .nan) { XCTFail("NaN equals nothing") }
    }
    return count
}

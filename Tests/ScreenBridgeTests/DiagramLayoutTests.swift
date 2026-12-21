import XCTest
import BridgeCore
@testable import ScreenBridge

final class DiagramLayoutTests: XCTestCase {
    private let size = CGSize(width: 660, height: DiagramLayout.height)

    private func screen(_ id: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> ScreenNode {
        ScreenNode(id: id, bounds: CGRect(x: x, y: y, width: w, height: h),
                   size: PhysicalSize(width: w, height: h))
    }

    func testEditorsFollowTheirOwnDisplayDuringADrag() throws {
        func diagram(_ y: CGFloat) -> CrossingDiagram {
            ScreenRouter(screens: [
                screen("left", x: -301, y: y, w: 301, h: 196),
                screen("main", x: 0, y: 0, w: 595, h: 335),
                screen("right", x: 595, y: -120, w: 336, h: 597)
            ], configuration: BridgeConfiguration()).diagram(from: "main")
        }
        let start = diagram(140)
        let layout = try XCTUnwrap(DiagramLayout(start, in: size))
        let left = layout.editorCenters(in: start, for: ["left"])
        XCTAssertNil(left["right"])
        let both = layout.editorCenters(in: start, for: ["left", "right"])
        XCTAssertEqual(left["left"], both["left"])
        for screen in start.screens where screen.id != "main" {
            let frame = layout.rect(screen.frame)
            let center = try XCTUnwrap(both[screen.id])
            XCTAssertEqual(center.x, frame.midX, accuracy: 0.01)
            XCTAssertGreaterThan(center.y, frame.maxY + DiagramLayout.labelSpace)
        }
        let preview = layout.editorCenters(in: diagram(110), for: ["left", "right"])
        XCTAssertEqual(preview["right"], both["right"])
        XCTAssertEqual(try XCTUnwrap(preview["left"]).y, try XCTUnwrap(both["left"]).y - 30 * layout.scale, accuracy: 0.01)
    }

    func testStackedEditorsStayClearOfDisplaysAndEachOther() throws {
        let picture = ScreenRouter(screens: [
            screen("above", x: 0, y: -300, w: 500, h: 300),
            screen("main", x: 0, y: 0, w: 500, h: 300),
            screen("below", x: 0, y: 300, w: 500, h: 300)
        ], configuration: BridgeConfiguration()).diagram(from: "main")
        let layout = try XCTUnwrap(DiagramLayout(picture, in: size))
        let centers = layout.editorCenters(in: picture, for: ["above", "below"])
        let w = DiagramLayout.editorWidth, h = DiagramLayout.editorHeight
        let boxes = centers.values.map { CGRect(x: $0.x - w / 2, y: $0.y - h / 2, width: w, height: h) }
        XCTAssertEqual(boxes.count, 2)
        for (index, box) in boxes.enumerated() {
            XCTAssertTrue(CGRect(x: 0, y: 0, width: size.width, height: size.height + h).contains(box))
            XCTAssertFalse(picture.screens.contains { layout.rect($0.frame).intersects(box) })
            XCTAssertFalse(boxes.prefix(index).contains { $0.intersects(box) })
        }
    }
}

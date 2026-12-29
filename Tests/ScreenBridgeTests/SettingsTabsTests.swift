import AppKit
import BridgeCore
import XCTest
@testable import ScreenBridge

final class SettingsTabsTests: XCTestCase {
    private final class Desk: DisplayArranger {
        let displays = [
            Display(id: "main", number: 0, name: "Main", bounds: CGDisplayBounds(CGMainDisplayID()),
                    size: PhysicalSize(width: 600, height: 338)),
            Display(id: "left", number: 1, name: "Left", bounds: CGRect(x: -1440, y: 180, width: 1440, height: 900),
                    size: PhysicalSize(width: 336, height: 210))
        ]

        func read() -> [ArrangedDisplay] {
            displays.map { ArrangedDisplay(id: $0.id, bounds: $0.bounds, main: $0.id == "main", mode: "test") }
        }
        func write(_ origins: [String: CGPoint]) -> Bool {
            XCTFail("Switching panes must not move displays")
            return false
        }
    }

    @MainActor private func makeTabs(_ preferences: AppPreferences) -> (SettingsTabs, Model) {
        _ = NSApplication.shared
        let desk = Desk()
        let log = DiagnosticLog(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let model = Model(arranger: desk, rehearsal: false, defaults: preferences, diagnostics: log,
                          readDisplays: { desk.displays })
        let updates = UpdateChecker(defaults: preferences, version: "1.0.0", development: true)
        return (SettingsTabs(model: model, updates: updates), model)
    }

    @MainActor func testSwitchingPanesAndExpandingContentKeepWindowFrame() {
        let preferences = AppPreferences()
        let (tabs, model) = makeTabs(preferences)
        XCTAssertEqual(model.mainID, "main")
        XCTAssertEqual(model.links.count, 1)
        let window = tabs.makeWindow(visibleFrame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let frame = window.frame
        for index in [0, 1, 2, 0, 1] {
            tabs.selectedTabViewItemIndex = index
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(window.frame, frame)
            XCTAssertEqual(model.crossingVisible, index == 1)
            if index == 0 { model.trusted.toggle() }
            if index == 1 { model.sizesRequested.toggle() }
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(window.frame, frame)
        }
        XCTAssertFalse(window.isVisible)
        let (restored, restoredModel) = makeTabs(preferences)
        XCTAssertEqual(restored.selectedTabViewItemIndex, 1)
        XCTAssertTrue(restoredModel.crossingVisible)
    }

    @MainActor func testAllPanesFitSmallVisibleFrameIncludingToolbar() {
        let (tabs, _) = makeTabs(AppPreferences())
        let screen = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = tabs.makeWindow(visibleFrame: screen)
        defer { window.close() }
        for index in 0...2 {
            tabs.selectedTabViewItemIndex = index
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(window.frame.width, screen.width)
            XCTAssertLessThanOrEqual(window.frame.height, screen.height)
            XCTAssertGreaterThan(window.contentLayoutRect.height, 0)
        }
        let smallFrame = window.frame
        let larger = NSRect(x: 0, y: 0, width: 1440, height: 900)
        SettingsTabs.fit(window, to: larger)
        XCTAssertGreaterThan(window.frame.width, smallFrame.width)
        XCTAssertGreaterThan(window.frame.height, smallFrame.height)
        XCTAssertTrue(larger.contains(window.frame))
        SettingsTabs.fit(window, to: screen)
        XCTAssertEqual(window.frame.size, smallFrame.size)
        XCTAssertTrue(screen.contains(window.frame))
    }

    @MainActor func testOverflowMenuCanReachAllPanesWithoutShortcuts() throws {
        let (tabs, _) = makeTabs(AppPreferences())
        let window = tabs.makeWindow(visibleFrame: NSRect(x: 0, y: 0, width: 560, height: 600))
        defer { window.close() }
        let toolbar = try XCTUnwrap(window.toolbar)
        if #available(macOS 15, *) { XCTAssertFalse(toolbar.allowsDisplayModeCustomization) }
        let menu = try XCTUnwrap(toolbar.items.first { $0.view != nil }?.menuFormRepresentation?.submenu)
        XCTAssertEqual(menu.items.map(\.title), tabs.tabViewItems.map(\.label))
        let frame = window.frame
        for index in [1, 2, 0] {
            XCTAssertTrue(menu.items[index].keyEquivalent.isEmpty)
            menu.performActionForItem(at: index)
            XCTAssertEqual(tabs.selectedTabViewItemIndex, index)
            XCTAssertEqual(window.frame, frame)
        }
    }
}

import XCTest
import CoreGraphics
import BridgeCore
@testable import ScreenBridge

final class AppEditionTests: XCTestCase {
    func testDiagnosticRequiresAnEnabledMouseTapOwnedByTheApp() {
        var tap = CGEventTapInformation()
        tap.tappingProcess = 123
        tap.eventsOfInterest = CGEventMask(1) << CGEventType.mouseMoved.rawValue
        tap.enabled = false
        XCTAssertEqual(TrackingDiagnostic.status(for: 123, taps: [tap]), .inactive)
        tap.enabled = true
        XCTAssertEqual(TrackingDiagnostic.status(for: 124, taps: [tap]), .inactive)
        XCTAssertEqual(TrackingDiagnostic.status(for: 123, taps: [tap]), .active)
        tap.eventsOfInterest = CGEventMask(1) << CGEventType.keyDown.rawValue
        XCTAssertEqual(TrackingDiagnostic.status(for: 123, taps: [tap]), .inactive)
    }

    private let dev = AppPreferences()

    func testRemoveOnlyReleaseUpdaterCacheAndRefuseRedirects() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent(AppEdition.releaseID)
        let cache = app.appendingPathComponent("org.sparkle-project.Sparkle")
        let other = app.appendingPathComponent("other")
        try AppPreferences.clearUpdateCache(in: root)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data([1]).write(to: other)
        try Data([2]).write(to: cache.appendingPathComponent("download.zip"))
        try AppPreferences.clearUpdateCache(in: root)
        XCTAssertFalse(fm.fileExists(atPath: cache.path))
        XCTAssertEqual(try Data(contentsOf: other), Data([1]))
        let target = root.appendingPathComponent("unrelated")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: cache, withDestinationURL: target)
        XCTAssertThrowsError(try AppPreferences.clearUpdateCache(in: root))
        XCTAssertTrue(fm.fileExists(atPath: target.path))
    }

    func testCleanupIncludesBothLegacyReleaseDomainsOnlyForRelease() {
        XCTAssertEqual(AppPreferences.cleanupDomains(for: AppEdition.releaseID),
                       ["local.screenbridge.app", "ScreenBridge.screenbridge.rehearsal", "local.screenbridge.app.rehearsal"])
        XCTAssertEqual(AppPreferences.cleanupDomains(for: AppEdition.devID),
                       ["local.screenbridge.app.dev", "ScreenBridgeDev.screenbridge.rehearsal"])
        XCTAssertTrue(AppPreferences.cleanupDomains(for: nil).isEmpty)
        XCTAssertTrue(AppPreferences.cleanupDomains(for: "local.screenbridge.app.other").isEmpty)
    }

    func testClearedPreferencesRejectLateWrites() throws {
        dev.set(true, forKey: "showMenuBarIcon")
        dev.set(true, forKey: "updates.automatic")
        let copy = dev.rehearsalCopy()
        XCTAssertTrue(copy.bool(forKey: "showMenuBarIcon"))
        XCTAssertNil(copy.object(forKey: "updates.automatic"))
        try copy.clearForExit()
        copy.set(true, forKey: "showMenuBarIcon")
        XCTAssertNil(copy.object(forKey: "showMenuBarIcon"))
        XCTAssertTrue(dev.bool(forKey: "showMenuBarIcon"))
    }

    func testOnlyCalibrationIsCopiedAndOnlyOnce() throws {
        var source = BridgeConfiguration()
        source.sizes["panel"] = PhysicalSize(width: 600, height: 320)
        source.pairs["seam"] = PairCalibration(offset: 12)
        source.crossBeyond = false
        source.correctCursor = true
        source.corners = ["1": CornerSetting(action: 3)]
        source.corner = 70
        let original = try JSONEncoder().encode(source)
        AppEdition.seedCalibration(into: dev, from: original)

        let copy = BridgeConfiguration.load(dev.data(forKey: "configuration"))
        XCTAssertEqual(source.sizes, copy.sizes)
        XCTAssertEqual(source.pairs, copy.pairs)
        XCTAssertTrue(copy.correctCursor)
        XCTAssertFalse(copy.crossBeyond)
        XCTAssertNil(copy.corners)
        XCTAssertEqual(copy.corner, BridgeConfiguration().corner)
        XCTAssertFalse(dev.bool(forKey: "resumeOnLaunch"))
        XCTAssertNil(dev.object(forKey: "arrangement.journal"))
        let edit = try JSONEncoder().encode(BridgeConfiguration())
        dev.set(edit, forKey: "configuration")
        AppEdition.seedCalibration(into: dev, from: original)
        XCTAssertEqual(dev.data(forKey: "configuration"), edit)
        dev.removeObject(forKey: "configuration")
        AppEdition.seedCalibration(into: dev, from: original)
        XCTAssertNil(dev.data(forKey: "configuration"))
    }

    func testInvalidSourceDoesNotOverwriteOrImportPreferencesLater() throws {
        AppEdition.seedCalibration(into: dev, from: Data("{}".utf8))
        XCTAssertNil(dev.data(forKey: "configuration"))
        AppEdition.seedCalibration(into: dev, from: try JSONEncoder().encode(BridgeConfiguration()))
        XCTAssertNil(dev.data(forKey: "configuration"))
    }

    @MainActor
    func testDevCannotUseReleaseFeedEvenWithSavedPreference() {
        dev.set(true, forKey: "updates.automatic")
        dev.set("9.0.0", forKey: "updates.latest")
        let updates = UpdateChecker(defaults: dev, version: "0.5.0", development: true)
        updates.setAutomatic(true)
        XCTAssertFalse(updates.canCheck)
        XCTAssertFalse(updates.automatic)
        XCTAssertNil(updates.menuUpdate)
        XCTAssertNil(updates.checkIfDue())
        XCTAssertNil(updates.checkNow())
    }

    func testOnlyOneInteractiveSessionCanOwnTheLock() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try withExtendedLifetime(XCTUnwrap(SessionLock(url: url))) {
            XCTAssertNil(SessionLock(url: url))
        }
        XCTAssertNotNil(SessionLock(url: url))
    }
}

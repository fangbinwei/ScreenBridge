import AppSparkle
import Sparkle
import XCTest
@testable import ScreenBridge

final class UpdateInstallerCallbackTests: XCTestCase {
    private struct Item: UpdateItem {
        var displayVersionString: String
        var versionString: String
        var fileURL: URL?
        var signingValidationStatus: SPUAppcastSigningValidationStatus = .succeeded
        var installationType = "application"

        init(_ version: ReleaseVersion, build: String) {
            displayVersionString = version.number
            versionString = build
            fileURL = version.archiveURL
        }
    }

    @MainActor
    func testSkippingResumedItemPreservesNewOfferUntilItIsSkipped() async throws {
        let older = try XCTUnwrap(ReleaseVersion("1.0.1"))
        let offered = try XCTUnwrap(ReleaseVersion("1.0.2"))
        let prefs = AppPreferences()
        prefs.set(true, forKey: "updates.automatic")
        let installer = FakeInstaller()
        let updates = UpdateChecker(defaults: prefs, version: "1.0.0", installer: installer, fetch: { offered })
        defer { updates.stopForExit() }
        await updates.checkIfDue()?.value

        func skip(_ item: Item) throws {
            installer.complete = nil
            updates.reviewUpdate()
            XCTAssertEqual(updates.status, .installing)
            let complete = try XCTUnwrap(installer.complete)
            let expected = try XCTUnwrap(installer.versions.last.flatMap(ReleaseVersion.init))
            XCTAssertEqual(expected, offered)
            let cycle = SparkleUpdateCycle<UpdateOutcome>()
            cycle.recordFound(.skip, stage: .installing, item: item, expected: expected, installedBuild: 10)
            complete(try XCTUnwrap(cycle.finish(.updates, error: nil)))
        }

        XCTAssertEqual(updates.available, offered)
        XCTAssertEqual(updates.menuUpdate, offered)
        try skip(Item(older, build: "11"))
        XCTAssertEqual(updates.status, .idle)
        XCTAssertEqual(updates.available, offered)
        XCTAssertEqual(updates.menuUpdate, offered)
        XCTAssertEqual(prefs.string(forKey: "updates.latest"), offered.number)
        XCTAssertNil(prefs.object(forKey: "updates.skipped"))

        try skip(Item(offered, build: "12"))
        XCTAssertEqual(updates.status, .skipped)
        XCTAssertNil(updates.available)
        XCTAssertNil(updates.menuUpdate)
        XCTAssertEqual(prefs.string(forKey: "updates.latest"), offered.number)
        XCTAssertEqual(prefs.string(forKey: "updates.skipped"), offered.number)
    }

    @MainActor
    func testSkipRequiresMatchingReleaseInEveryStage() async throws {
        let offered = try XCTUnwrap(ReleaseVersion("1.0.2"))
        let older = try XCTUnwrap(ReleaseVersion("1.0.1"))
        let current = Item(offered, build: "12")
        var wrongVersion = current
        wrongVersion.displayVersionString = older.number
        var wrongURL = current
        wrongURL.fileURL = older.archiveURL
        var unsigned = current
        unsigned.signingValidationStatus = .failed
        var package = current
        package.installationType = "package"

        for stage: SPUUserUpdateStage in [.notDownloaded, .downloaded, .installing] {
            func skip(_ item: Item, expected: ReleaseVersion? = offered, error: Error? = nil) -> UpdateOutcome? {
                let cycle = SparkleUpdateCycle<UpdateOutcome>()
                cycle.recordFound(.skip, stage: stage, item: item, expected: expected, installedBuild: 10)
                return cycle.finish(.updates, error: error)
            }
            XCTAssertEqual(skip(current), .skipped)
            XCTAssertEqual(skip(Item(offered, build: "13")), .skipped)
            XCTAssertEqual(skip(current, expected: nil), .dismissed)
            for item in [Item(older, build: "11"), wrongVersion, wrongURL, unsigned, package,
                         Item(offered, build: "012"), Item(offered, build: "10")] {
                XCTAssertEqual(skip(item), .dismissed, "\(stage) \(item)")
                XCTAssertEqual(skip(item, error: CancellationError()), .failed, "\(stage) \(item)")
            }
        }

        let resumed = SparkleUpdateCycle<UpdateOutcome>()
        resumed.recordFound(.dismiss, stage: .installing, item: Item(older, build: "11"),
                            expected: offered, installedBuild: 10)
        XCTAssertEqual(resumed.finish(.updates, error: nil), .staged)
    }
}

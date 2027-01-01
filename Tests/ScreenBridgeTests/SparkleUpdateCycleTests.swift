import AppSparkle
@testable import ScreenBridge
import Sparkle
import XCTest

final class SparkleUpdateCycleTests: XCTestCase {
    @MainActor
    func testInstallingSkipDependsOnPrompt() async {
        let found = SparkleUpdateCycle<UpdateOutcome>()
        found.record(.skip, stage: .installing, matchesExpected: true)
        XCTAssertEqual(found.finish(.updates, error: nil), .skipped)
        let ready = SparkleUpdateCycle<UpdateOutcome>()
        ready.recordReady(.skip)
        XCTAssertEqual(ready.finish(.updates, error: nil), .dismissed)
    }

    @MainActor
    func testSkipForAnotherReleaseKeepsCurrentOffer() async {
        for stage: SPUUserUpdateStage in [.notDownloaded, .downloaded, .installing] {
            let current = SparkleUpdateCycle<UpdateOutcome>()
            current.record(.skip, stage: stage, matchesExpected: false)
            XCTAssertEqual(current.finish(.updates, error: nil), .dismissed)
        }
    }

    @MainActor
    func testEveryChoiceAndError() async {
        for stage: SPUUserUpdateStage in [.notDownloaded, .downloaded, .installing] {
            for choice: SPUUserUpdateChoice in [.install, .skip, .dismiss] {
                let expected: UpdateOutcome
                if choice == .skip { expected = .skipped }
                else if choice == .dismiss && stage == .installing { expected = .staged }
                else { expected = .dismissed }
                for error: Error? in [nil, CancellationError(), URLError(.cannotConnectToHost)] {
                    let current = SparkleUpdateCycle<UpdateOutcome>()
                    current.record(choice, stage: stage, matchesExpected: true)
                    XCTAssertNil(current.finish(.updatesInBackground, error: error))
                    XCTAssertNil(current.finish(.updateInformation, error: error))
                    XCTAssertEqual(current.finish(.updates, error: error), error == nil ? expected : .failed)
                    current.recordReady(.dismiss)
                    XCTAssertNil(current.finish(.updates, error: nil))
                }
            }
        }
    }

    @MainActor
    func testFinalChoiceOverridesFirstPrompt() async throws {
        let unknown = try XCTUnwrap(SPUUserUpdateChoice(rawValue: 999))
        for choice: SPUUserUpdateChoice in [.skip, .install, .dismiss, unknown] {
            let current = SparkleUpdateCycle<UpdateOutcome>()
            current.record(.skip, stage: .downloaded, matchesExpected: true)
            current.recordReady(choice)
            XCTAssertEqual(current.finish(.updates, error: nil), choice == .dismiss ? .staged : .dismissed)
        }
        let current = SparkleUpdateCycle<UpdateOutcome>()
        current.record(.dismiss, stage: .installing, matchesExpected: true)
        current.record(.install, stage: .installing, matchesExpected: true)
        XCTAssertEqual(current.finish(.updates, error: nil), .dismissed)
    }

    @MainActor
    func testOtherErrorsCannotPolluteManualCheck() async {
        for other: SPUUpdateCheck in [.updatesInBackground, .updateInformation] {
            let current = SparkleUpdateCycle<UpdateOutcome>()
            current.record(.skip, stage: .notDownloaded, matchesExpected: true)
            XCTAssertNil(current.finish(other, error: URLError(.timedOut)))
            XCTAssertEqual(current.finish(.updates, error: nil), .skipped)
        }
    }

    @MainActor
    func testReplyBeforeSynchronousCompletion() async {
        let current = SparkleUpdateCycle<UpdateOutcome>()
        current.record(.skip, stage: .downloaded, matchesExpected: true)
        var replies: [SPUUserUpdateChoice] = []
        let respond = SparkleUpdateDialog.forward(current.recordReady) { choice in
            replies.append(choice)
            XCTAssertEqual(current.finish(.updates, error: nil), .staged)
        }
        respond(.dismiss)
        XCTAssertEqual(replies, [.dismiss])
        XCTAssertNil(current.finish(.updates, error: nil))
    }

    @MainActor
    func testLateReadyDoesNotAffectNewCycle() async {
        let first = SparkleUpdateCycle<UpdateOutcome>()
        let next = SparkleUpdateCycle<UpdateOutcome>()
        var observer = first.recordReady
        var replies: [SPUUserUpdateChoice] = []
        let respond = SparkleUpdateDialog.forward(observer) { replies.append($0) }
        observer = next.recordReady
        XCTAssertEqual(first.finish(.updates, error: CancellationError()), .failed)
        respond(.dismiss)
        XCTAssertEqual(replies, [.dismiss])
        XCTAssertNil(first.finish(.updates, error: nil))
        XCTAssertEqual(next.finish(.updates, error: nil), .dismissed)
    }
}

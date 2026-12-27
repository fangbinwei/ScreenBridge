import XCTest
@testable import ScreenBridge

/// Serve real URLSession requests in memory. No DNS lookup, public site or shared defaults.
private final class FeedFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard request.url == URL(string: "https://screenbridge.nicelittle.app/appcast.json") else {
            XCTFail("Unexpected request or redirect")
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "ScreenBridge")
        XCTAssertNil(request.httpBody)
        let fixture = request.value(forHTTPHeaderField: "X-Fixture")!
        var url = request.url!
        var status = 200
        var headers = [String: String]()
        var body = #"{"version":"1.10.0","url":"https://example.org/fake"}"#
        switch fixture {
        case "wrongHost": url = URL(string: "https://example.org/appcast.json")!
        case "maintenance": status = 503
        case "redirect":
            let target = URL(string: "https://example.org/redirect")!
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil,
                                           headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        case "html": body = "<h1>Not deployed</h1>"
        case "beta": body = #"{"version":"1.2.0-beta.1"}"#
        case "empty": body = "{}"
        case "huge": body += String(repeating: " ", count: 4096)
        case "declaredHuge": headers["Content-Length"] = "4097"
        case "limit":
            body += String(repeating: " ", count: 4096 - body.utf8.count)
            headers["Content-Length"] = "4096"
        case "offline": client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return
        default: break
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class UpdateCheckerTests: XCTestCase {
    private let settings = AppPreferences()

    private func load(_ fixture: String) async throws -> ReleaseVersion {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FeedFixture.self]
        config.httpAdditionalHeaders = ["X-Fixture": fixture]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        return try await UpdateFeed.read(from: session)
    }

    func testStableVersionGrammarAndOrdering() throws {
        let versions = ["0.0.0", "0.9.9", "0.10.0", "0.10.12", "1.0.0", "10.0.0"]
        let parsed = try versions.map { try XCTUnwrap(ReleaseVersion($0)) }
        XCTAssertEqual(parsed.reversed().sorted(), parsed)
        for value in ["", ".", "0.1", "v1.2.3", "1.2.3.4", "1..3", "01.0.9", "1.-1.0", "0.0.+1",
                      "1.2.3\n", "1.0.0-beta", "1.2.3+5", "1.2.3/foo", "1000000000.2.3", "０.０.０"] {
            XCTAssertNil(ReleaseVersion(value), value)
        }
    }

    func testVersionOnlyFeedCannotSupplyDownloadURL() async throws {
        let latest = try await load("good")
        XCTAssertEqual(latest.number, "1.10.0")
        let atLimit = try await load("limit")
        XCTAssertEqual(atLimit, latest)
        XCTAssertEqual(latest.releaseURL.absoluteString, "https://github.com/fangbinwei/ScreenBridge/releases/tag/v1.10.0")
    }

    func testUnavailableOrInvalidFeed() async {
        for name in ["wrongHost", "maintenance", "redirect", "html", "beta", "empty", "huge", "declaredHuge", "offline"] {
            do {
                _ = try await load(name)
                XCTFail("Accepted " + name)
            } catch {
                XCTAssertNotEqual((error as? URLError)?.code, .timedOut, name)
            }
        }
    }

    @MainActor func testClearCancelsManualCheckAndPreventsRestart() async throws {
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: { ReleaseVersion("2.0.0")! })
        let pending = try XCTUnwrap(checker.checkNow())
        try settings.clearForExit()
        checker.stopForExit()
        await pending.value
        XCTAssertTrue(pending.isCancelled)
        XCTAssertNil(checker.available)
        XCTAssertNil(checker.checkNow())
        XCTAssertNil(settings.object(forKey: "updates.latest"))
    }

    @MainActor func testOfflineDefaultAndManualCheck() async {
        var calls = 0
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: {
            calls += 1
            return ReleaseVersion("1.0.0")!
        })
        XCTAssertFalse(checker.automatic)
        XCTAssertNil(checker.checkIfDue())
        let first = checker.checkNow()
        XCTAssertEqual(checker.status, .checking)
        await checker.checkNow()?.value
        await first?.value
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(checker.status, .current)
        XCTAssertNil(checker.available)
        XCTAssertFalse(checker.automatic)
    }

    @MainActor func testDailyScheduleSkipRelaunchAndNewVersion() async {
        var date = Date()
        var feed = "0.10.0"
        var calls = 0
        func app(_ installed: String = "0.9.9") -> UpdateChecker {
            UpdateChecker(defaults: settings, version: installed, now: { date }) {
                calls += 1
                return ReleaseVersion(feed)!
            }
        }
        settings.set(true, forKey: "updates.automatic")
        let checker = app()
        await checker.checkIfDue()?.value
        XCTAssertEqual(checker.menuUpdate?.number, feed)
        XCTAssertEqual(app().menuUpdate?.number, feed)
        XCTAssertNil(app(feed).available)
        checker.skip()
        XCTAssertNil(checker.available)
        XCTAssertEqual(checker.status, .skipped)
        let restarted = app()
        XCTAssertNil(restarted.menuUpdate)
        date.addTimeInterval(86399)
        XCTAssertNil(restarted.checkIfDue())
        date.addTimeInterval(1)
        await restarted.checkIfDue()?.value
        XCTAssertEqual(calls, 2)
        XCTAssertNil(restarted.available)
        await restarted.checkNow()?.value
        XCTAssertEqual(restarted.available?.number, feed)
        XCTAssertTrue(restarted.showingSkippedVersion)
        XCTAssertNil(restarted.menuUpdate)
        date.addTimeInterval(86400)
        feed = "1.0.0"
        await restarted.checkIfDue()?.value
        XCTAssertEqual(restarted.menuUpdate?.number, feed)
        restarted.setAutomatic(false)
        XCTAssertFalse(app().automatic)
        XCTAssertNil(restarted.menuUpdate)
        restarted.setAutomatic(true)
        XCTAssertEqual(restarted.menuUpdate?.number, feed)
        XCTAssertEqual(calls, 4)
    }

    @MainActor func testCancelAndManualOverrideDuringBackgroundCheck() async {
        settings.set(true, forKey: "updates.automatic")
        settings.set("1.1.0", forKey: "updates.skipped")
        var calls = 0
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: {
            calls += 1
            return ReleaseVersion("1.1.0")!
        })
        let task = checker.checkIfDue()
        checker.setAutomatic(false)
        await task?.value
        XCTAssertEqual(calls, 0)
        XCTAssertNil(checker.available)
        XCTAssertNil(settings.string(forKey: "updates.latest"))
        XCTAssertEqual(checker.status, .idle)
        checker.setAutomatic(true)
        XCTAssertEqual(checker.status, .checking)
        let manual = checker.checkNow()
        checker.setAutomatic(false)
        await manual?.value
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(checker.available?.number, "1.1.0")
        XCTAssertFalse(checker.automatic)
    }

    @MainActor func testOutageAndClockChange() async {
        settings.set(true, forKey: "updates.automatic")
        settings.set("2.0.0", forKey: "updates.latest")
        settings.set(Date.distantFuture, forKey: "updates.lastAttempt")
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: { throw URLError(.timedOut) })
        await checker.checkIfDue()?.value
        XCTAssertEqual(checker.status, .idle)
        XCTAssertEqual(checker.available?.number, "2.0.0")
        XCTAssertNil(checker.checkIfDue())
        let development = UpdateChecker(defaults: settings, version: nil)
        XCTAssertNil(development.checkNow())
        XCTAssertNil(development.checkIfDue())
        let newer = UpdateChecker(defaults: settings, version: "2.1.0", fetch: { ReleaseVersion("2.0.0")! })
        await newer.checkNow()?.value
        XCTAssertEqual(newer.status, .current)
        XCTAssertNil(newer.available)
    }

    @MainActor func testRetryAfterOfflineLaunchThenResumeDailySchedule() async {
        var date = Date()
        var calls = 0
        settings.set(true, forKey: "updates.automatic")
        func app() -> UpdateChecker {
            UpdateChecker(defaults: settings, version: "0.9.0", now: { date }) {
                calls += 1
                if calls == 1 { throw URLError(.notConnectedToInternet) }
                return ReleaseVersion("1.0.0")!
            }
        }
        let first = app()
        await first.checkIfDue()?.value
        XCTAssertEqual(first.status, .idle)
        let restarted = app()
        date.addTimeInterval(3599)
        XCTAssertNil(restarted.checkIfDue())
        date.addTimeInterval(1)
        await restarted.checkIfDue()?.value
        XCTAssertEqual(restarted.menuUpdate?.number, "1.0.0")
        date.addTimeInterval(3600)
        XCTAssertNil(restarted.checkIfDue())
        XCTAssertEqual(calls, 2)
    }

    @MainActor func testOptOutDuringManualFailureClearsCachedBadge() async {
        settings.set(true, forKey: "updates.automatic")
        settings.set("2.0.0", forKey: "updates.latest")
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: { throw URLError(.timedOut) })
        XCTAssertNotNil(checker.menuUpdate)
        let pending = checker.checkNow()
        checker.setAutomatic(false)
        await pending?.value
        XCTAssertEqual(checker.status, .failed)
        XCTAssertNil(checker.menuUpdate)
        XCTAssertNil(checker.available)
    }

    @MainActor func testUnrelatedBuildCannotCheckOfficialFeed() async {
        settings.set(true, forKey: "updates.automatic")
        settings.set("2.0.0", forKey: "updates.latest")
        for repo in ["", "other/ScreenBridge", "../invalid", "https://example.org"] {
            let checker = UpdateChecker(defaults: settings, version: "1.0.0", repository: repo)
            checker.setAutomatic(true)
            XCTAssertFalse(checker.canCheck)
            XCTAssertFalse(checker.automatic)
            XCTAssertNil(checker.menuUpdate)
            XCTAssertNil(checker.checkIfDue())
            XCTAssertNil(checker.checkNow())
        }
    }
}

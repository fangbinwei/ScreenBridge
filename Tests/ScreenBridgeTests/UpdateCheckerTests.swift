import XCTest
@testable import ScreenBridge

@MainActor
final class FakeInstaller: UpdateInstalling {
    var focusCount = 0
    func focus() { focusCount += 1 }
    var versions: [String] = []
    var sources: [UpdateOffer.Source] = []
    var complete: ((UpdateOutcome) -> Void)?
    var refuse = false

    func present(_ offer: UpdateOffer, completion: @escaping (UpdateOutcome) -> Void) throws {
        if refuse { throw URLError(.cannotLoadFromNetwork) }
        versions.append(offer.version.number)
        sources.append(offer.source)
        complete = completion
    }
}

// Adapt version-only fixtures to the primary lookup. Tests never implicitly
// contact the real website when they simulate a GitHub error.
extension UpdateChecker {
    convenience init(defaults: AppPreferences, version: String?, repository: String = UpdateFeed.repository,
                     development: Bool = false, installer: UpdateInstalling? = nil,
                     fallback: (() async throws -> ReleaseVersion)? = nil,
                     now: @escaping () -> Date = Date.init,
                     fetch: @escaping () async throws -> ReleaseVersion) {
        self.init(defaults: defaults, version: version, repository: repository, development: development,
                  installer: installer, website: fallback, now: now, github: {
            UpdateOffer(version: try await fetch(), source: .website)
        })
    }
}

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
        case "dns": client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost)); return
        case "timeout": client?.urlProtocol(self, didFailWithError: URLError(.timedOut)); return
        case "tls": client?.urlProtocol(self, didFailWithError: URLError(.serverCertificateUntrusted)); return
        case "cancel": client?.urlProtocol(self, didFailWithError: URLError(.cancelled)); return
        case "unknown":
            let error = NSError(domain: "Fixture", code: 404,
                                userInfo: [NSLocalizedDescriptionKey: CheckFailureCase.untrusted])
            client?.urlProtocol(self, didFailWithError: error)
            return
        case "auth": status = 401
        case "networkAuth": status = 511
        case "authRequired": client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired)); return
        case "authCancelled": client?.urlProtocol(self, didFailWithError: URLError(.userCancelledAuthentication)); return
        case "proxy": status = 407
        case "rate": status = 429
        case "access": status = 403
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

    @MainActor func testManualFailureReasonsAndRecovery() async throws {
        var inputs = CheckFailureCase.cases.map { ($0.feedFixture, $0.reason) }
        inputs += [("offline", "offline"), ("tls", "tls"), ("access", "http"),
                   ("auth", "authenticationRequired"), ("authRequired", "authenticationRequired"),
                   ("redirect", "sourceRejected"), ("wrongHost", "sourceRejected"),
                   ("huge", "tooLarge"), ("declaredHuge", "tooLarge"),
                   ("beta", "invalidVersion"), ("empty", "invalid")]
        XCTAssertEqual(Set(inputs.map { $0.1 }), Set(CheckFailure.allCases.map { $0.rawValue }))
        for (id, reason) in inputs {
            let defaults = AppPreferences()
            defaults.set(true, forKey: "updates.automatic")
            defaults.set("1.1.0", forKey: "updates.latest")
            let installer = FakeInstaller()
            var next = id
            let checker = UpdateChecker(defaults: defaults, version: "1.0.0", installer: installer, fetch: {
                try await self.load(next)
            })
            await checker.checkNow()?.value
            XCTAssertEqual(checker.status, .failed(try XCTUnwrap(CheckFailure(rawValue: reason))), id)
            XCTAssertEqual(checker.menuUpdate?.number, "1.1.0", id)
            XCTAssertTrue(defaults.bool(forKey: "updates.retry"), id)
            XCTAssertNil(checker.checkIfDue(), id)
            next = "limit"
            let pending = try XCTUnwrap(checker.checkNow())
            XCTAssertEqual(checker.status, .checking, id)
            await pending.value
            XCTAssertEqual(checker.menuUpdate?.number, "1.10.0", id)
            XCTAssertEqual(checker.status, .idle, id)
            XCTAssertFalse(defaults.bool(forKey: "updates.retry"), id)
            XCTAssertTrue(installer.versions.isEmpty, id)
            checker.stopForExit()
        }
    }

    @MainActor func testAutomaticFailureAndCancellationAreSilent() async throws {
        settings.set(true, forKey: "updates.automatic")
        settings.set("1.1.0", forKey: "updates.latest")
        let log = recordingLog()
        XCTAssertNotNil(log.begin())
        var next = "maintenance"
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: {
            try await self.load(next)
        })
        let automatic = try XCTUnwrap(checker.checkIfDue())
        await automatic.value
        XCTAssertEqual(checker.status, .idle)
        XCTAssertTrue(settings.bool(forKey: "updates.retry"))
        next = "cancel"
        let manual = try XCTUnwrap(checker.checkNow(recording: log.current))
        await manual.value
        XCTAssertEqual(checker.status, .idle)
        XCTAssertEqual(checker.menuUpdate?.number, "1.1.0")
        XCTAssertNil(CheckFailure.reason(for: CancellationError()))
        XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])
        checker.stopForExit()
    }

    private func recordingLog() -> DiagnosticLog {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return DiagnosticLog(folder: root)
    }

    private func savedReport(_ log: DiagnosticLog) throws -> [String: Any] {
        let data = try Data(contentsOf: log.finish())
        let text = String(decoding: data, as: UTF8.self)
        for marker in ["test-token-493", "synthetic", "host.invalid", "hidden493", "Fixture"] {
            XCTAssertFalse(text.contains(marker), marker)
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @MainActor func testOnlyManualFailureCategoryEntersRecording() async throws {
        let log = recordingLog()
        var fixture = "unknown"
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: {
            try await self.load(fixture)
        })
        await checker.checkNow(recording: log.current)?.value
        XCTAssertEqual(checker.status, .failed(.unavailable))
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.fileURL.path))
        XCTAssertNotNil(log.begin())
        XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])

        XCTAssertNotNil(log.begin())
        await checker.checkNow(recording: log.current)?.value
        fixture = "good"
        await checker.checkNow(recording: log.current)?.value
        let report = try savedReport(log)
        XCTAssertEqual(report["lastManualUpdateFailure"] as? String, "unavailable")
        XCTAssertEqual(report["failureReason"] as? String, "")
        XCTAssertEqual(report["failed"] as? Bool, false)
        XCTAssertNotNil(log.begin())
        XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])
    }

    @MainActor func testJoinedCheckStaysWithOriginalRecording() async throws {
        let log = recordingLog()
        settings.set(true, forKey: "updates.automatic")
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: {
            throw URLError(.timedOut)
        })
        defer { checker.stopForExit() }
        let background = try XCTUnwrap(checker.checkIfDue())
        XCTAssertNotNil(log.begin())
        XCTAssertEqual(checker.checkNow(recording: log.current), background)
        await background.value
        XCTAssertEqual(checker.status, .failed(.timeout))
        XCTAssertEqual(try savedReport(log)["lastManualUpdateFailure"] as? String, "timeout")

        XCTAssertNotNil(log.begin())
        let pending = try XCTUnwrap(checker.checkNow(recording: log.current))
        XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])
        XCTAssertNotNil(log.begin())
        XCTAssertEqual(checker.checkNow(recording: log.current), pending)
        await pending.value
        XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])

        let beforeRecording = try XCTUnwrap(checker.checkNow(recording: log.current))
        XCTAssertNotNil(log.begin())
        await beforeRecording.value
        XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])
    }

    @MainActor func testCancellingReturnedCheckAllowsManualRetry() async throws {
        var calls = 0
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: {
            calls += 1
            return try XCTUnwrap(ReleaseVersion("1.0.0"))
        })
        let cancelled = try XCTUnwrap(checker.checkNow())
        cancelled.cancel()
        await cancelled.value
        XCTAssertFalse(checker.busy, "Cancelled check still busy")
        let retry = try XCTUnwrap(checker.checkNow())
        XCTAssertNotEqual(cancelled, retry, "Retry reused cancelled task")
        await retry.value
        XCTAssertEqual(calls, 1, "Retry must fetch")
        XCTAssertEqual(checker.status, .current)
    }

    @MainActor func testCancelledResponseCannotOverwriteReplacement() async throws {
        let log = recordingLog()
        XCTAssertNotNil(log.begin())
        let started = expectation(description: "First transport suspended")
        var reply: CheckedContinuation<ReleaseVersion, Never>?
        var calls = 0
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: {
            calls += 1
            if calls == 1 {
                return await withCheckedContinuation {
                    reply = $0
                    started.fulfill()
                }
            }
            return ReleaseVersion("1.1.0")!
        })
        let old = try XCTUnwrap(checker.checkNow(recording: log.current))
        await fulfillment(of: [started], timeout: 3)
        old.cancel()
        let retry = try XCTUnwrap(checker.checkNow())
        XCTAssertNotEqual(old, retry)
        reply?.resume(returning: ReleaseVersion("9.9.9")!)
        await retry.value
        await old.value
        XCTAssertFalse(checker.busy)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(checker.available?.number, "1.1.0")
        XCTAssertEqual(settings.string(forKey: "updates.latest"), "1.1.0")
        XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])
    }

    @MainActor func testCancellationWhileFetchingReleasesManualRecording() async throws {
        let log = recordingLog()
        XCTAssertNotNil(log.begin())
        var cancel: Task<Void, Never>?
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: {
            cancel?.cancel()
            throw URLError(.timedOut)
        })
        cancel = try XCTUnwrap(checker.checkNow(recording: log.current))
        await cancel?.value
        XCTAssertFalse(checker.busy)
        XCTAssertEqual(checker.status, .idle)
        await checker.checkNow()?.value
        XCTAssertEqual(checker.status, .failed(.timeout))
        XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])
    }

    @MainActor func testEnableDuringManualFailureAfterClockRollback() async throws {
        for rollback in [false, true] {
            var now = Date()
            var requests = 0
            let defaults = AppPreferences()
            let checker = UpdateChecker(defaults: defaults, version: "1.0.0", now: { now }, fetch: {
                requests += 1
                throw URLError(.timedOut)
            })
            let manual = try XCTUnwrap(checker.checkNow())
            if rollback { now.addTimeInterval(-1) }
            checker.setAutomatic(true)
            await manual.value
            XCTAssertEqual(requests, 1)
            XCTAssertTrue(checker.automatic)
            XCTAssertTrue(defaults.bool(forKey: "updates.retry"))
            let timer = Mirror(reflecting: checker).children.first { $0.label == "timer" }?.value as? Timer
            XCTAssertEqual(timer?.isValid, true, "Retry must stay scheduled")
            if let timer { XCTAssertEqual(timer.fireDate.timeIntervalSinceNow, 3600, accuracy: 3.0) }
            now.addTimeInterval(rollback ? 3601 : 3600)
            await checker.checkIfDue()?.value
            XCTAssertEqual(requests, 2)
            checker.stopForExit()
        }
    }

    @MainActor func testGitHubOfferNeedsNoWebsiteAndRequiresExplicitReview() async throws {
        let installer = FakeInstaller()
        settings.set(true, forKey: "updates.automatic")
        let xml = Data("signed fixture".utf8)
        let release = UpdateOffer(version: ReleaseVersion("1.2.0")!, source: .github(xml))
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", installer: installer, website: {
            XCTFail("A successful GitHub check must not contact the website")
            throw CheckFailure.timeout
        }, github: { release })
        defer { checker.stopForExit() }
        await checker.checkIfDue()?.value
        XCTAssertEqual(checker.menuUpdate, release.version)
        XCTAssertFalse(settings.bool(forKey: "updates.retry"))
        XCTAssertEqual(settings.string(forKey: "updates.latest"), "1.2.0")
        await checker.checkNow()?.value
        XCTAssertEqual(checker.status, .idle)
        XCTAssertTrue(installer.versions.isEmpty)
        checker.reviewUpdate()
        XCTAssertEqual(installer.sources, [.github(xml)])
        installer.complete?(.dismissed)
        let restarted = UpdateChecker(defaults: settings, version: "1.0.0", installer: installer)
        restarted.reviewUpdate()
        XCTAssertEqual(installer.sources, [.github(xml), .cached])
        installer.complete?(.dismissed)
        checker.skip()
        XCTAssertNil(checker.menuUpdate)
        await checker.checkNow()?.value
        XCTAssertTrue(checker.showingSkippedVersion)
        XCTAssertNil(checker.menuUpdate)
    }

    @MainActor func testWebsiteFallbackUpdatesCacheAndUsesSignedWebsiteFeed() async throws {
        let installer = FakeInstaller()
        settings.set(true, forKey: "updates.automatic")
        settings.set("1.2.0", forKey: "updates.skipped")
        var version = "1.2.0"
        var order: [String] = []
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", installer: installer, website: {
            order.append("website")
            return ReleaseVersion(version)!
        }, github: {
            order.append("github")
            throw CheckFailure.rateLimit
        })
        defer { checker.stopForExit() }
        await checker.checkIfDue()?.value
        XCTAssertNil(checker.available)
        XCTAssertFalse(settings.bool(forKey: "updates.retry"))
        XCTAssertEqual(settings.string(forKey: "updates.latest"), "1.2.0")
        XCTAssertEqual(order, ["github", "website"])
        await checker.checkNow()?.value
        XCTAssertTrue(checker.showingSkippedVersion)
        XCTAssertNil(checker.menuUpdate)
        version = "1.3.0"
        await checker.checkNow()?.value
        XCTAssertEqual(checker.menuUpdate?.number, version)
        XCTAssertTrue(installer.versions.isEmpty)
        checker.reviewUpdate()
        XCTAssertEqual(installer.sources, [.website])
        installer.complete?(.dismissed)
        XCTAssertEqual(order, ["github", "website", "github", "website", "github", "website"])
    }

    @MainActor func testReviewOfOutdatedBadgeRequiresCheckingAndConfirmingAgain() async {
        settings.set(true, forKey: "updates.automatic")
        settings.set("1.1.0", forKey: "updates.latest")
        let installer = FakeInstaller()
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", installer: installer,
                                    fetch: { ReleaseVersion("1.2.0")! })
        defer { checker.stopForExit() }
        checker.reviewUpdate()
        installer.complete?(.releaseChanged)
        XCTAssertEqual(checker.status, .checkAgain)
        XCTAssertNil(checker.available)
        XCTAssertNil(settings.string(forKey: "updates.latest"))
        checker.reviewUpdate()
        XCTAssertEqual(installer.versions, ["1.1.0"])
        await checker.checkNow()?.value
        XCTAssertEqual(checker.menuUpdate?.number, "1.2.0")
        XCTAssertEqual(installer.versions, ["1.1.0"])
        checker.reviewUpdate()
        XCTAssertEqual(installer.versions, ["1.1.0", "1.2.0"])
    }

    @MainActor func testStaleGitHubResponseCannotClearNewerBadge() async {
        settings.set(true, forKey: "updates.automatic")
        settings.set("1.2.0", forKey: "updates.latest")
        var website = "1.0.0"
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fallback: {
            ReleaseVersion(website)!
        }, fetch: { ReleaseVersion("1.0.0")! })
        defer { checker.stopForExit() }
        await checker.checkNow()?.value
        XCTAssertEqual(checker.status, .failed(.invalidVersion))
        XCTAssertTrue(settings.bool(forKey: "updates.retry"))
        XCTAssertEqual(checker.menuUpdate?.number, "1.2.0")
        website = "1.3.0"
        await checker.checkNow()?.value
        XCTAssertEqual(checker.menuUpdate?.number, "1.3.0")
        XCTAssertFalse(settings.bool(forKey: "updates.retry"))
    }

    @MainActor func testLocalListenerFailureCanUseWebsiteButCancellationStops() async throws {
        let xml = Data("fixture".utf8)
        let result = try await UpdateInstaller.handoff(xml) { _ in throw URLError(.cannotConnectToHost) }
        XCTAssertNil(result)
        do {
            _ = try await UpdateInstaller.handoff(xml) { _ in throw CancellationError() }
            XCTFail("Cancellation must not contact the website")
        } catch is CancellationError {}
    }

    @MainActor func testStaleWebsiteDoesNotReplaceNewerCachedVersion() async {
        settings.set(true, forKey: "updates.automatic")
        settings.set("1.2.0", forKey: "updates.latest")
        var tag = "1.0.0"
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fallback: {
            ReleaseVersion(tag)!
        }, fetch: { throw CheckFailure.server })
        defer { checker.stopForExit() }
        for stale in ["1.1.0", "1.0.0", "0.9.0"] {
            tag = stale
            await checker.checkNow()?.value
            XCTAssertEqual(checker.status, .failed(.invalidVersion))
            XCTAssertTrue(settings.bool(forKey: "updates.retry"))
            XCTAssertEqual(checker.menuUpdate?.number, "1.2.0")
            XCTAssertEqual(settings.string(forKey: "updates.latest"), "1.2.0")
        }
        tag = "1.2.0"
        await checker.checkNow()?.value
        XCTAssertEqual(checker.status, .idle)
        XCTAssertFalse(settings.bool(forKey: "updates.retry"))
    }

    @MainActor func testPrimaryAuthenticationCancellationIsSilent() async throws {
        let log = recordingLog()
        XCTAssertNotNil(log.begin())
        var calls = 0
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fallback: {
            calls += 1
            return ReleaseVersion("1.2.0")!
        }, fetch: { throw URLError(.userCancelledAuthentication) })
        await checker.checkNow(recording: log.current)?.value
        XCTAssertEqual(calls, 0, "Cancelling authentication must not start a second request")
        XCTAssertEqual(checker.status, .idle)
        XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])
        XCTAssertFalse(checker.busy)
    }

    @MainActor func testAuthenticationStopsFallbackWithoutGuessingProxy() async throws {
        let log = recordingLog()
        settings.set(true, forKey: "updates.automatic")
        settings.set("1.1.0", forKey: "updates.latest")
        var fixture = "auth"
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fallback: {
            XCTFail("Unexpected fallback during authentication")
            throw CheckFailure.unavailable
        }, fetch: { try await self.load(fixture) })
        defer { checker.stopForExit() }

        for (input, reason): (String, CheckFailure) in [
            ("auth", .authenticationRequired), ("authRequired", .authenticationRequired),
            ("networkAuth", .authenticationRequired), ("proxy", .proxyConnection)
        ] {
            XCTAssertNotNil(log.begin())
            fixture = input
            await checker.checkNow(recording: log.current)?.value
            XCTAssertEqual(checker.status, .failed(reason))
            fixture = "authCancelled"
            await checker.checkNow(recording: log.current)?.value
            XCTAssertEqual(checker.status, .idle)
            XCTAssertEqual(checker.menuUpdate?.number, "1.1.0")
            XCTAssertTrue(settings.bool(forKey: "updates.retry"))
            XCTAssertEqual(try savedReport(log)["lastManualUpdateFailure"] as? String, reason.rawValue)
        }
        fixture = "good"
        await checker.checkNow()?.value
        XCTAssertEqual(checker.available?.number, "1.10.0")
        XCTAssertFalse(settings.bool(forKey: "updates.retry"))
    }

    @MainActor func testClientCertificateChallengesDoNotStartFallback() async throws {
        let log = recordingLog()
        for code: URLError.Code in [.clientCertificateRequired, .clientCertificateRejected] {
            XCTAssertNotNil(log.begin())
            var calls = 0
            let checker = UpdateChecker(defaults: AppPreferences(), version: "1.0.0", fallback: {
                calls += 1
                return ReleaseVersion("1.2.0")!
            }, fetch: { throw URLError(code) })
            await checker.checkNow(recording: log.current)?.value
            XCTAssertEqual(calls, 0, "Client authentication must not start a second request (\(code.rawValue))")
            XCTAssertEqual(checker.status, .failed(.authenticationRequired))
            XCTAssertEqual(try savedReport(log)["lastManualUpdateFailure"] as? String, "authenticationRequired")
            XCTAssertFalse(checker.busy)
        }
    }

    @MainActor func testServerCertificateFailuresAllowIndependentWebsiteLookup() async {
        let version = ReleaseVersion("1.2.0")!
        for code: URLError.Code in [.serverCertificateHasBadDate, .serverCertificateUntrusted,
                                     .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
                                     .secureConnectionFailed] {
            let checker = UpdateChecker(defaults: AppPreferences(), version: "1.0.0", fallback: {
                version
            }, fetch: { throw URLError(code) })
            await checker.checkNow()?.value
            XCTAssertEqual(checker.status, .idle, String(code.rawValue))
            XCTAssertEqual(checker.available, version)
        }
    }

    @MainActor func testNoFallbackForSuccessBlockedOrCancelledChecks() async {
        let forbidden: () async throws -> ReleaseVersion = {
            XCTFail("Unexpected metadata request")
            throw CheckFailure.unavailable
        }
        settings.set(true, forKey: "updates.automatic")
        for checker in [
            UpdateChecker(defaults: settings, version: "1.0.0", development: true, fallback: forbidden, fetch: forbidden),
            UpdateChecker(defaults: settings, version: "1.0.0", repository: "other/fork", fallback: forbidden, fetch: forbidden)
        ] {
            XCTAssertNil(checker.checkNow())
            XCTAssertNil(checker.checkIfDue())
        }
        var failure: Error? = CheckFailure.offline
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fallback: forbidden, fetch: {
            if let failure { throw failure }
            return ReleaseVersion("1.0.0")!
        })
        defer { checker.stopForExit() }
        await checker.checkIfDue()?.value
        XCTAssertEqual(checker.status, .idle)
        for error: Error in [CheckFailure.offline, CheckFailure.proxyConnection, CancellationError(), URLError(.cancelled)] {
            failure = error
            await checker.checkNow()?.value
            XCTAssertEqual(checker.status, CheckFailure.reason(for: error).map(UpdateChecker.Status.failed) ?? .idle)
        }
        failure = nil
        await checker.checkNow()?.value
        XCTAssertEqual(checker.status, .current)
    }

    @MainActor func testManualConsensusAfterSkippedReleaseIsWithdrawn() async {
        let defaults = AppPreferences()
        defaults.set(true, forKey: "updates.automatic")
        let installer = FakeInstaller()
        let source = UpdateOffer.Source.github(Data("fixture".utf8))
        var latest = "0.6.8"
        let checker = UpdateChecker(defaults: defaults, version: "0.6.6", installer: installer,
                                    website: { ReleaseVersion("0.6.7")! }, github: {
            UpdateOffer(version: ReleaseVersion(latest)!, source: source)
        })
        defer { checker.stopForExit() }

        await checker.checkNow()?.value
        XCTAssertEqual(checker.menuUpdate?.number, "0.6.8")
        checker.skip()
        latest = "0.6.7"
        checker.onAvailabilityChange = { [weak checker] in XCTAssertNil(checker?.menuUpdate) }
        for _ in 0..<2 {
            await checker.checkNow()?.value
            XCTAssertEqual(checker.status, .idle)
            XCTAssertEqual(checker.available?.number, "0.6.7")
            XCTAssertFalse(checker.showingSkippedVersion)
            XCTAssertNil(checker.menuUpdate)
            XCTAssertEqual(defaults.string(forKey: "updates.latest"), "0.6.8")
            XCTAssertEqual(defaults.string(forKey: "updates.skipped"), "0.6.8")
            XCTAssertTrue(installer.versions.isEmpty)
        }
        checker.reviewUpdate()
        XCTAssertEqual(installer.versions, ["0.6.7"])
        XCTAssertEqual(installer.sources, [source])
        installer.complete?(.skipped)
        XCTAssertNil(checker.available)
        XCTAssertEqual(defaults.string(forKey: "updates.skipped"), "0.6.8")

        checker.onAvailabilityChange = nil
        latest = "0.6.9"
        await checker.checkNow()?.value
        XCTAssertEqual(checker.menuUpdate?.number, "0.6.9")
    }

    @MainActor func testInstalledConsensusAfterWithdrawalResumesDailyChecks() async throws {
        for manual in [true, false] {
            let defaults = AppPreferences()
            defaults.set(true, forKey: "updates.automatic")
            defaults.set("0.6.8", forKey: "updates.latest")
            defaults.set("0.6.8", forKey: "updates.skipped")
            var now = Date()
            var calls: [String] = []
            let checker = UpdateChecker(defaults: defaults, version: "0.6.7", fallback: {
                calls.append("website")
                return ReleaseVersion("0.6.7")!
            }, now: { now }, fetch: {
                calls.append("github")
                return ReleaseVersion("0.6.7")!
            })
            defer { checker.stopForExit() }
            let log = recordingLog()
            XCTAssertNotNil(log.begin())
            let task = try XCTUnwrap(manual ? checker.checkNow(recording: log.current) : checker.checkIfDue())
            await task.value
            XCTAssertEqual(checker.status, .current, "manual = \(manual)")
            XCTAssertNil(checker.available)
            XCTAssertNil(checker.menuUpdate)
            XCTAssertFalse(defaults.bool(forKey: "updates.retry"))
            XCTAssertEqual(calls, ["github", "website"])
            let report = try savedReport(log)
            XCTAssertNil(report["lastManualUpdateFailure"])
            XCTAssertNil(report["lastManualGitHubFailure"])
            XCTAssertNil(report["lastManualWebsiteFailure"])
            now.addTimeInterval(3600)
            if let early = checker.checkIfDue() {
                XCTFail("Unexpected hourly retry, manual = \(manual)")
                await early.value
                continue
            }
            now.addTimeInterval(23 * 3600)
            let daily = try XCTUnwrap(checker.checkIfDue())
            await daily.value
            XCTAssertEqual(calls, ["github", "website", "github", "website"])
            XCTAssertEqual(checker.status, .current)
            XCTAssertNil(checker.available)
            XCTAssertEqual(defaults.string(forKey: "updates.latest"), "0.6.8")
            XCTAssertEqual(defaults.string(forKey: "updates.skipped"), "0.6.8")
        }
    }

    @MainActor func testFailedManualAlternativeNeedsFreshAgreementOnNextCheck() async throws {
        settings.set(true, forKey: "updates.automatic")
        settings.set("0.6.8", forKey: "updates.latest")
        settings.set("0.6.8", forKey: "updates.skipped")
        let installer = FakeInstaller()
        let offered = try XCTUnwrap(ReleaseVersion("0.6.7"))
        let source = UpdateOffer.Source.github(Data("fixture".utf8))
        var website = offered
        var calls: [String] = []
        let checker = UpdateChecker(defaults: settings, version: "0.6.6", installer: installer, website: {
            calls.append("website")
            return website
        }, github: {
            calls.append("github")
            return UpdateOffer(version: offered, source: source)
        })
        defer { checker.stopForExit() }
        await checker.checkNow()?.value
        checker.reviewUpdate()
        XCTAssertEqual(checker.status, .installing)
        // A mismatched Sparkle item ends the cycle with an error, even if signed.
        let other = try XCTUnwrap(ReleaseVersion("0.6.8"))
        XCTAssertFalse(offered.accepts(displayVersion: other.number, build: "51", installedBuild: 49,
                                       url: other.archiveURL, signed: true, installationType: "application"))
        installer.complete?(.failed)
        XCTAssertEqual(checker.status, .installFailed)
        XCTAssertFalse(checker.holdsUpdateFiles)
        XCTAssertEqual(checker.installed?.number, "0.6.6")
        XCTAssertEqual(checker.available, offered)
        XCTAssertNil(checker.menuUpdate)
        XCTAssertEqual(settings.string(forKey: "updates.latest"), "0.6.8")
        XCTAssertEqual(settings.string(forKey: "updates.skipped"), "0.6.8")

        // Retrying the same review must not silently switch to another feed.
        checker.reviewUpdate()
        XCTAssertEqual(installer.sources, [source, source])
        XCTAssertNil(checker.menuUpdate)
        installer.complete?(.failed)

        website = try XCTUnwrap(ReleaseVersion("0.6.6"))
        let retry = try XCTUnwrap(checker.checkNow())
        XCTAssertNil(checker.available)
        await retry.value
        XCTAssertEqual(checker.status, .failed(.invalidVersion))
        XCTAssertNil(checker.available)
        checker.reviewUpdate()
        website = offered
        await checker.checkNow()?.value
        XCTAssertEqual(checker.available, offered)
        XCTAssertNil(checker.menuUpdate)
        XCTAssertEqual(calls, ["github", "website", "github", "website", "github", "website"])
        XCTAssertEqual(installer.versions, ["0.6.7", "0.6.7"])
        XCTAssertEqual(settings.string(forKey: "updates.latest"), "0.6.8")
        XCTAssertEqual(settings.string(forKey: "updates.skipped"), "0.6.8")
    }

    @MainActor func testManualAlternativeRequiresFreshAgreementAboveInstalled() async {
        settings.set("0.6.9", forKey: "updates.latest")
        settings.set("0.6.9", forKey: "updates.skipped")
        let installer = FakeInstaller()
        var primary: String? = "0.6.7"
        var secondary: String? = "0.6.7"
        var source = UpdateOffer.Source.website
        let checker = UpdateChecker(defaults: settings, version: "0.6.6", installer: installer, website: {
            guard let secondary else { throw CheckFailure.invalidVersion }
            return ReleaseVersion(secondary)!
        }, github: {
            guard let primary else { throw CheckFailure.invalidVersion }
            return UpdateOffer(version: ReleaseVersion(primary)!, source: source)
        })
        await checker.checkNow()?.value
        XCTAssertTrue(checker.showingManualAlternative)
        checker.reviewUpdate()
        XCTAssertEqual(installer.sources, [.website])
        installer.complete?(.releaseChanged)
        XCTAssertNil(checker.available)
        XCTAssertEqual(settings.string(forKey: "updates.latest"), "0.6.9")
        await checker.checkNow()?.value
        XCTAssertTrue(checker.showingManualAlternative)

        let pairs: [(String?, String?)] = [
            (nil, "0.6.7"), ("0.6.7", nil), ("0.6.7", "0.6.8"), ("0.6.8", "0.6.7"),
            (nil, "0.6.6"), ("0.6.6", nil), ("0.6.6", "0.6.7"), ("0.6.7", "0.6.6"),
            ("0.6.5", "0.6.5")
        ]
        for pair in pairs {
            (primary, secondary) = pair
            await checker.checkNow()?.value
            XCTAssertEqual(checker.status, .failed(.invalidVersion))
            XCTAssertNil(checker.available)
        }
        source = .cached
        for cached in ["0.6.6", "0.6.7"] {
            primary = cached
            secondary = cached
            await checker.checkNow()?.value
            XCTAssertEqual(checker.status, .failed(.invalidVersion))
            XCTAssertNil(checker.available)
        }
        XCTAssertEqual(settings.string(forKey: "updates.latest"), "0.6.9")
        XCTAssertEqual(settings.string(forKey: "updates.skipped"), "0.6.9")
    }

    @MainActor func testAgreementCannotReplaceVisibleOrUnskippedRelease() async {
        await verifyHigherReleasePreserved(installed: "0.6.6")
        await verifyHigherReleasePreserved(installed: "0.6.7")
    }

    @MainActor private func verifyHigherReleasePreserved(installed: String) async {
        for skipped in [true, false] {
            settings.set("0.6.8", forKey: "updates.latest")
            settings.set(skipped ? "0.6.8" : "0.6.7", forKey: "updates.skipped")
            var primary = "0.6.7"
            let checker = UpdateChecker(defaults: settings, version: installed, fallback: {
                ReleaseVersion("0.6.7")!
            }, fetch: { ReleaseVersion(primary)! })
            if !skipped {
                // Automatic notices are off, but the high-water release was never skipped.
                await checker.checkNow()?.value
                XCTAssertEqual(checker.status, .failed(.invalidVersion))
                XCTAssertNil(checker.available)
            }
            primary = "0.6.8"
            await checker.checkNow()?.value
            XCTAssertEqual(checker.showingSkippedVersion, skipped)
            primary = "0.6.7"
            await checker.checkNow()?.value
            XCTAssertEqual(checker.status, .failed(.invalidVersion))
            XCTAssertEqual(checker.available?.number, "0.6.8")
            XCTAssertFalse(checker.showingManualAlternative)
        }
    }

    @MainActor func testOnlyLiveManualJoinCanRevealEarlierConsensus() async throws {
        try await verifyDelayedConsensus(installed: "0.6.6")
        try await verifyDelayedConsensus(installed: "0.6.7")
    }

    @MainActor private func verifyDelayedConsensus(installed: String) async throws {
        enum Action: CaseIterable { case background, join, cancel, exit, replace, changeSkip, changeLatest, changeBoth }
        for action in Action.allCases {
            let defaults = AppPreferences()
            defaults.set(true, forKey: "updates.automatic")
            defaults.set("0.6.8", forKey: "updates.latest")
            defaults.set("0.6.8", forKey: "updates.skipped")
            let started = expectation(description: "Awaiting website")
            var reply: CheckedContinuation<ReleaseVersion, Never>?
            var primary = "0.6.7"
            let checker = UpdateChecker(defaults: defaults, version: installed, fallback: {
                await withCheckedContinuation {
                    reply = $0
                    started.fulfill()
                }
            }, fetch: { ReleaseVersion(primary)! })
            defer { checker.stopForExit() }
            let pending = try XCTUnwrap(checker.checkIfDue())
            await fulfillment(of: [started], timeout: 3)
            let response = try XCTUnwrap(reply)
            let log = recordingLog()
            XCTAssertNotNil(log.begin())
            if action != .background {
                XCTAssertEqual(checker.checkNow(recording: log.current), pending)
            }
            switch action {
            case .cancel: pending.cancel()
            case .exit: checker.stopForExit()
            case .replace:
                pending.cancel()
                primary = "0.6.9"
                await checker.checkNow()?.value
            case .changeSkip: defaults.removeObject(forKey: "updates.skipped")
            case .changeLatest, .changeBoth:
                defaults.set("0.6.9", forKey: "updates.latest")
                if action == .changeBoth { defaults.set("0.6.9", forKey: "updates.skipped") }
            case .join, .background: break
            }
            response.resume(returning: ReleaseVersion("0.6.7")!)
            await pending.value
            let report = try savedReport(log)
            XCTAssertEqual(checker.menuUpdate?.number, action == .replace ? "0.6.9" : nil)
            let newer = action == .replace || action == .changeLatest || action == .changeBoth
            XCTAssertEqual(defaults.string(forKey: "updates.latest"), newer ? "0.6.9" : "0.6.8")
            let current = installed == "0.6.7"
            if action == .join || (action == .background && current) {
                XCTAssertEqual(checker.status, current ? .current : .idle)
                XCTAssertEqual(checker.available?.number, current ? nil : "0.6.7")
                XCTAssertEqual(checker.showingManualAlternative, !current)
                XCTAssertNil(report["lastManualGitHubFailure"])
                XCTAssertNil(report["lastManualWebsiteFailure"])
                XCTAssertNil(report["lastManualUpdateFailure"])
                XCTAssertFalse(defaults.bool(forKey: "updates.retry"))
                checker.stopForExit()
                XCTAssertNil(checker.available)
            } else {
                XCTAssertEqual(checker.available?.number, action == .replace ? "0.6.9" : nil)
                if action == .changeSkip || action == .changeLatest || action == .changeBoth {
                    XCTAssertEqual(checker.status, .failed(.invalidVersion))
                } else {
                    XCTAssertEqual(checker.status, .idle)
                }
            }
        }
    }

    @MainActor func testEarlierWebsiteVersionCannotReplaceHiddenGitHubVersion() async {
        settings.set("1.3.0", forKey: "updates.latest")
        settings.set("1.3.0", forKey: "updates.skipped")
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fallback: {
            ReleaseVersion("1.2.0")!
        }, fetch: { throw CheckFailure.server })
        await checker.checkNow()?.value
        XCTAssertEqual(checker.status, .failed(.invalidVersion))
        XCTAssertNil(checker.available)
        XCTAssertEqual(settings.string(forKey: "updates.skipped"), "1.3.0")
    }

    @MainActor func testFallbackCurrentIsSuccessAndManualDiagnosticsDistinguishSources() async throws {
        let log = recordingLog()
        var offlineWebsite = false
        var githubFailure = true
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fallback: {
            if offlineWebsite { throw CheckFailure.server }
            return ReleaseVersion("1.0.0")!
        }, fetch: {
            if githubFailure { throw URLError(.timedOut) }
            return ReleaseVersion("1.0.0")!
        })
        XCTAssertNotNil(log.begin())
        await checker.checkNow(recording: log.current)?.value
        XCTAssertEqual(checker.status, .current)
        XCTAssertFalse(settings.bool(forKey: "updates.retry"))
        let success = try savedReport(log)
        XCTAssertNil(success["lastManualUpdateFailure"])
        XCTAssertNil(success["lastManualWebsiteFailure"])
        XCTAssertEqual(success["lastManualGitHubFailure"] as? String, "timeout")

        offlineWebsite = true
        XCTAssertNotNil(log.begin())
        await checker.checkNow(recording: log.current)?.value
        XCTAssertEqual(checker.status, .failed(.server))
        XCTAssertTrue(settings.bool(forKey: "updates.retry"))
        let both = try savedReport(log)
        XCTAssertEqual(both["lastManualUpdateFailure"] as? String, "server")
        XCTAssertEqual(both["lastManualWebsiteFailure"] as? String, "server")
        XCTAssertEqual(both["lastManualGitHubFailure"] as? String, "timeout")

        XCTAssertNotNil(log.begin())
        await checker.checkNow(recording: log.current)?.value
        githubFailure = false
        await checker.checkNow(recording: log.current)?.value
        let recovered = try savedReport(log)
        XCTAssertEqual(recovered["lastManualUpdateFailure"] as? String, "server")
        XCTAssertNil(recovered["lastManualWebsiteFailure"])
        XCTAssertNil(recovered["lastManualGitHubFailure"])
    }

    @MainActor func testFallbackCancellationPreservesEarlierDiagnostic() async throws {
        let log = recordingLog()
        settings.set(true, forKey: "updates.automatic")
        settings.set("1.1.0", forKey: "updates.latest")
        var primary = CheckFailure.offline
        var secondary: Error = CancellationError()
        var requests = 0
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fallback: {
            requests += 1
            throw secondary
        }, fetch: { throw primary })
        defer { checker.stopForExit() }

        XCTAssertNotNil(log.begin())
        await checker.checkNow(recording: log.current)?.value
        XCTAssertEqual(checker.status, .failed(.offline))
        primary = .timeout
        for error: Error in [CancellationError(), URLError(.cancelled), URLError(.userCancelledAuthentication)] {
            secondary = error
            await checker.checkNow(recording: log.current)?.value
            XCTAssertEqual(checker.status, .idle)
            XCTAssertFalse(checker.busy)
        }
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(try savedReport(log)["lastManualUpdateFailure"] as? String, "offline")

        for error: Error in [URLError(.userAuthenticationRequired), CheckFailure.proxyConnection, CheckFailure.server] {
            XCTAssertNotNil(log.begin())
            secondary = error
            await checker.checkNow(recording: log.current)?.value
            let reason = try XCTUnwrap(CheckFailure.reason(for: error))
            XCTAssertEqual(checker.status, .failed(reason))
            let report = try savedReport(log)
            XCTAssertEqual(report["lastManualUpdateFailure"] as? String, reason.rawValue)
            XCTAssertEqual(report["lastManualGitHubFailure"] as? String, "timeout")
            XCTAssertEqual(report["lastManualWebsiteFailure"] as? String, reason.rawValue)
        }
        XCTAssertEqual(requests, 6)
        XCTAssertEqual(checker.menuUpdate?.number, "1.1.0")
        XCTAssertTrue(settings.bool(forKey: "updates.retry"))
    }

    @MainActor func testDelayedWebsiteReplyRespectsRecordingAndExit() async throws {
        let log = recordingLog()
        for exit in [false, true] {
            let settings = AppPreferences()
            let started = expectation(description: "Website request")
            var reply: CheckedContinuation<ReleaseVersion, Never>?
            let checker = UpdateChecker(defaults: settings, version: "1.0.0", fallback: {
                await withCheckedContinuation {
                    reply = $0
                    started.fulfill()
                }
            }, fetch: { throw CheckFailure.invalid })
            XCTAssertNotNil(log.begin())
            let pending = try XCTUnwrap(checker.checkNow(recording: log.current))
            await fulfillment(of: [started], timeout: 3)
            XCTAssertEqual(checker.status, .checkingWebsite)
            XCTAssertTrue(checker.busy)
            XCTAssertNil(try savedReport(log)["lastManualUpdateFailure"])
            XCTAssertNotNil(log.begin())
            XCTAssertEqual(checker.checkNow(recording: log.current), pending)
            if exit { checker.stopForExit() }
            reply?.resume(returning: ReleaseVersion("1.2.0")!)
            await pending.value
            XCTAssertFalse(checker.busy)
            XCTAssertEqual(checker.status, .idle)
            let report = try savedReport(log)
            XCTAssertNil(report["lastManualUpdateFailure"])
            XCTAssertNil(report["lastManualGitHubFailure"])
            XCTAssertEqual(settings.string(forKey: "updates.latest"), exit ? nil : "1.2.0")
        }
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

    func testInstallerRequiresExactSignedReleaseAndHigherBuild() throws {
        let v = try XCTUnwrap(ReleaseVersion("0.6.1"))
        let url = "https://github.com/fangbinwei/ScreenBridge/releases/download/v0.6.1/ScreenBridge-0.6.1-universal.zip"
        func accepts(_ path: String, _ number: String = "0.6.1", _ build: String = "44",
                     signed: Bool = true, type: String = "application") -> Bool {
            v.accepts(displayVersion: number, build: build, installedBuild: 43, url: URL(string: path),
                      signed: signed, installationType: type)
        }
        XCTAssertTrue(accepts(url))
        XCTAssertFalse(accepts(url, signed: false))
        XCTAssertFalse(accepts(url, type: "package"))
        XCTAssertFalse(accepts(url, "0.6.2"))
        for build in ["-1", "42", "43", "044", "abc", "44.1"] { XCTAssertFalse(accepts(url, v.number, build)) }
        for change in [("github.com","github.com.invalid"), ("https","http"), ("universal","source"),
                       ("fangbinwei","fork"), ("0.6.1","0.5.0")] {
            XCTAssertFalse(accepts(url.replacingOccurrences(of: change.0, with: change.1)))
        }
        XCTAssertFalse(accepts(url + "?redirect=1"))
    }

    @MainActor func testOnlyExplicitActionCanInstallAndSkipPersists() async {
        let installer = FakeInstaller()
        settings.set(true, forKey: "updates.automatic")
        let checker = UpdateChecker(defaults: settings, version: "0.6.0", installer: installer,
                                    fetch: { ReleaseVersion("0.6.1")! })
        checker.reviewUpdate()
        let task = checker.checkIfDue()
        checker.reviewUpdate()
        await task?.value
        XCTAssertTrue(installer.versions.isEmpty)
        checker.reviewUpdate()
        checker.reviewUpdate()
        checker.skip()
        checker.setAutomatic(false)
        XCTAssertTrue(checker.automatic)
        XCTAssertNil(checker.checkNow())
        XCTAssertEqual(checker.status, .installing)
        XCTAssertEqual(installer.versions, ["0.6.1"])
        XCTAssertEqual(installer.focusCount, 1)
        installer.complete?(.dismissed)
        XCTAssertEqual(checker.menuUpdate?.number, "0.6.1")
        checker.reviewUpdate()
        installer.complete?(.skipped)
        XCTAssertEqual(checker.status, .skipped)
        XCTAssertNil(checker.available)
        XCTAssertEqual(settings.string(forKey: "updates.skipped"), "0.6.1")
    }

    @MainActor func testFractionalCheckBoundaries() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let installed = try XCTUnwrap(ReleaseVersion("1.0.0"))
        for (elapsed, retry, due) in [(86_399.75, false, false), (3_599.75, true, false),
                                      (-0.25, false, true), (-0.25, true, true)] {
            let defaults = AppPreferences()
            defaults.set(true, forKey: "updates.automatic")
            defaults.set(retry, forKey: "updates.retry")
            defaults.set(now.addingTimeInterval(-elapsed), forKey: "updates.lastAttempt")
            var calls = 0
            let checker = UpdateChecker(defaults: defaults, version: installed.number, now: { now }) {
                calls += 1
                return installed
            }
            defer { checker.stopForExit() }
            await checker.checkIfDue()?.value
            XCTAssertEqual(calls, due ? 1 : 0, "elapsed=\(elapsed) retry=\(retry)")
        }
    }

    func testInstallReplyUsesExistingFallback() {
        XCTAssertEqual(UpdateOutcome.outcome(for: .install, stage: .notDownloaded), .dismissed)
        XCTAssertEqual(UpdateOutcome.outcome(for: .install, stage: .downloaded), .dismissed)
        XCTAssertEqual(UpdateOutcome.outcome(for: .install, stage: .installing), .dismissed)
    }

    @MainActor func testInstallingChoiceAndDeferredUpdateRetainCache() async {
        XCTAssertEqual(UpdateOutcome.outcome(for: .skip, stage: .notDownloaded), .skipped)
        XCTAssertEqual(UpdateOutcome.outcome(for: .skip, stage: .installing), .dismissed)
        XCTAssertEqual(UpdateOutcome.outcome(for: .dismiss, stage: .downloaded), .dismissed)
        XCTAssertEqual(UpdateOutcome.outcome(for: .dismiss, stage: .installing), .staged)
        let installer = FakeInstaller()
        let checker = UpdateChecker(defaults: settings, version: "0.6.0", installer: installer,
                                    fetch: { ReleaseVersion("0.6.1")! })
        var closed = 0
        checker.onInstallerClosed = { closed += 1 }
        await checker.checkNow()?.value
        checker.reviewUpdate()
        XCTAssertTrue(checker.holdsUpdateFiles)
        XCTAssertEqual(closed, 0)
        installer.complete?(.staged)
        XCTAssertEqual(closed, 1)
        XCTAssertTrue(checker.holdsUpdateFiles)
        XCTAssertEqual(checker.status, .staged)
        XCTAssertNil(checker.checkNow())
        checker.reviewUpdate()
        checker.skip()
        XCTAssertEqual(installer.versions.count, 1)
        XCTAssertNil(settings.string(forKey: "updates.skipped"))
    }

    @MainActor func testInstallerDisabledForDevForkAndClearedApp() async throws {
        let installer = FakeInstaller()
        for disabled in [true, false] {
            let checker = UpdateChecker(defaults: settings, version: "0.6.0",
                                        repository: disabled ? UpdateFeed.repository : "example/fork",
                                        development: disabled, installer: installer,
                                        fetch: { ReleaseVersion("1.0.0")! })
            XCTAssertFalse(checker.supportsInstallation)
            XCTAssertNil(checker.checkNow())
            checker.reviewUpdate()
        }
        let checker = UpdateChecker(defaults: settings, version: "0.6.0", installer: installer,
                                    fetch: { ReleaseVersion("0.6.1")! })
        await checker.checkNow()?.value
        try settings.clearForExit()
        checker.reviewUpdate()
        XCTAssertTrue(installer.versions.isEmpty)
    }

    @MainActor func testInstallationFailureKeepsGitHubAndRetryAvailable() async {
        let installer = FakeInstaller()
        let checker = UpdateChecker(defaults: settings, version: "0.6.0", installer: installer,
                                    fetch: { ReleaseVersion("0.6.1")! })
        await checker.checkNow()?.value
        installer.refuse = true
        checker.reviewUpdate()
        XCTAssertEqual(checker.status, .installFailed)
        installer.refuse = false
        checker.reviewUpdate()
        installer.complete?(.failed)
        XCTAssertFalse(checker.busy)
        XCTAssertEqual(checker.status, .installFailed)
        XCTAssertEqual(checker.available?.releaseURL.absoluteString, "https://github.com/fangbinwei/ScreenBridge/releases/tag/v0.6.1")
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

    @MainActor func testLateAutomaticResultCannotReplaceManualResult() async throws {
        try await checkCancelledResponse(automaticReturnsFirst: false)
    }

    @MainActor func testLateAutomaticResultCannotFinishPendingManualCheck() async throws {
        try await checkCancelledResponse(automaticReturnsFirst: true)
    }

    @MainActor private func checkCancelledResponse(automaticReturnsFirst: Bool) async throws {
        settings.set(true, forKey: "updates.automatic")
        let automaticStarted = expectation(description: "automatic request entered fetch")
        let manualStarted = expectation(description: "manual request entered fetch")
        var starts = [automaticStarted, manualStarted]
        var pending: [CheckedContinuation<ReleaseVersion, Error>] = []

        // A server can deliver a response after cancellation. Hold both replies
        // on the main actor so the test controls which arrives first.
        @MainActor func fetch() async throws -> ReleaseVersion {
            guard !starts.isEmpty else { throw CancellationError() }
            return try await withCheckedThrowingContinuation { reply in
                pending.append(reply)
                starts.removeFirst().fulfill()
            }
        }
        let checker = UpdateChecker(defaults: settings, version: "1.0.0", fetch: { try await fetch() })
        defer {
            checker.stopForExit()
            starts.removeAll()
            for reply in pending { reply.resume(throwing: CancellationError()) }
        }
        let automatic = try XCTUnwrap(checker.checkIfDue())
        await fulfillment(of: [automaticStarted], timeout: 5)
        guard pending.count == 1 else { return XCTFail("Expected an automatic request") }
        checker.setAutomatic(false)
        XCTAssertTrue(automatic.isCancelled)
        let manual = try XCTUnwrap(checker.checkNow())
        guard manual != automatic else { return XCTFail("Manual check joined a cancelled request") }
        await fulfillment(of: [manualStarted], timeout: 5)
        guard pending.count == 2 else { return XCTFail("Expected a separate manual request") }

        if automaticReturnsFirst {
            pending.removeFirst().resume(returning: ReleaseVersion("3.0.0")!)
            await automatic.value
            XCTAssertEqual(checker.status, .checking)
            XCTAssertNil(checker.available)
            XCTAssertNil(settings.string(forKey: "updates.latest"))
            XCTAssertEqual(checker.checkNow(), manual)
        }
        pending.removeLast().resume(returning: ReleaseVersion("2.0.0")!)
        await manual.value
        if !automaticReturnsFirst {
            pending.removeFirst().resume(returning: ReleaseVersion("3.0.0")!)
            await automatic.value
        }
        XCTAssertEqual(checker.status, .idle)
        XCTAssertEqual(checker.available?.number, "2.0.0")
        XCTAssertEqual(settings.string(forKey: "updates.latest"), "2.0.0")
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
        XCTAssertEqual(checker.status, .failed(.timeout))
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

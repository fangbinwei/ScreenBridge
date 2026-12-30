import XCTest
@testable import ScreenBridge

/// Intercept every request, including any attempt to follow a redirect.
private final class GitHubFeedFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let endpoint = "https://api.github.com/repos/\(UpdateFeed.repository)/releases/latest"
        guard var url = request.url, url.absoluteString == endpoint,
              let fixture = request.value(forHTTPHeaderField: "X-Fixture") else {
            XCTFail("Unexpected GitHub request or redirect")
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "ScreenBridge")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.httpBody)
        XCTAssertNil(request.httpBodyStream)

        let limit = 128 * 1024
        var status = 200
        var headers = ["Content-Type": "application/json"]
        var release: [String: Any] = [
            "tag_name": "v1.10.0", "draft": false, "prerelease": false,
            "name": "v9.9.9", "html_url": "https://example.invalid/release",
            "assets": [["browser_download_url": "https://example.invalid/fake.zip"]]
        ]
        switch fixture {
        case "wrongHost": url = URL(string: "https://example.invalid/releases/latest")!
        case "wrongPath": url = URL(string: "https://api.github.com/repos/other/fork/releases/latest")!
        case "redirect":
            let target = URL(string: "https://example.invalid/redirect")!
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil,
                                           headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        case "partial": status = 206
        case "rate": status = 429
        case "exhausted": status = 403; headers["X-RateLimit-Remaining"] = "0"
        case "retryAfter": status = 403; headers["Retry-After"] = "60"
        case "forbidden": status = 403
        case "embedded": release["body"] = "Notes\r\n<!-- screenbridge-appcast-v1:PGZlZWQvPg== -->\r\n"
        case "corrupt": release["body"] = "<!-- screenbridge-appcast-v1:!! -->"
        case "maintenance": status = 503
        case "draft": release["draft"] = true
        case "prerelease": release["prerelease"] = true
        case "missingDraft": release.removeValue(forKey: "draft")
        case "missingPrerelease": release.removeValue(forKey: "prerelease")
        case "nullFlag": release["draft"] = NSNull()
        case "stringFlag": release["prerelease"] = "false"
        case "missingTag": release.removeValue(forKey: "tag_name")
        case "declaredHuge": headers["Content-Length"] = String(limit + 1)
        case "limit", "streamedHuge", "stable": break
        default: release["tag_name"] = fixture
        }
        var data = try! JSONSerialization.data(withJSONObject: release)
        if fixture == "limit" || fixture == "streamedHuge" {
            data.append(Data(repeating: 0x20, count: limit - data.count))
            if fixture == "limit" { headers["Content-Length"] = String(limit) }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        if fixture == "streamedHuge" { client?.urlProtocol(self, didLoad: Data([0x20])) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class GitHubFeedTests: XCTestCase {
    private func load(_ fixture: String) async throws -> UpdateOffer {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GitHubFeedFixture.self]
        config.httpAdditionalHeaders = ["X-Fixture": fixture]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        return try await UpdateFeed.readGitHub(from: session)
    }

    func testOnlyStableTagSuppliesVersionAndLinkAtOrBelowLimit() async throws {
        for fixture in ["stable", "limit"] {
            let version = try await load(fixture).version
            XCTAssertEqual(version.number, "1.10.0")
            XCTAssertEqual(version.releaseURL.absoluteString,
                           "https://github.com/\(UpdateFeed.repository)/releases/tag/v1.10.0")
        }
    }

    func testOnlyOneCanonicalMarkerSuppliesXML() async throws {
        let embedded = try await load("embedded")
        XCTAssertEqual(embedded.source, .github(Data("<feed/>".utf8)))
        for fixture in ["stable", "corrupt"] {
            let release = try await load(fixture)
            XCTAssertEqual(release.source, .website)
        }
        let prefix = "<!-- screenbridge-appcast-v1:"
        let marker = prefix + "YQ== -->"
        for notes in ["", prefix + " -->", marker + "\n" + marker, marker + "\n" + prefix,
                      " " + marker, marker + " extra", prefix + "YR== -->", prefix + "Y Q== -->",
                      prefix + "https://example.invalid -->"] {
            XCTAssertNil(UpdateFeed.embeddedFeed(notes), notes)
        }
        for size in [16384, 16385] {
            let xml = Data(repeating: 42, count: size)
            let notes = prefix + xml.base64EncodedString() + " -->"
            XCTAssertEqual(UpdateFeed.embeddedFeed(notes), size == 16384 ? xml : nil)
        }
    }

    func testRateLimitIsDistinguishedFromOrdinaryForbidden() async {
        for name in ["exhausted", "retryAfter", "rate", "forbidden"] {
            do {
                _ = try await load(name)
                XCTFail("Unexpected success: " + name)
            } catch {
                XCTAssertEqual(CheckFailure.reason(for: error), name == "forbidden" ? .http : .rateLimit)
            }
        }
    }

    func testReviewReusesExactXMLAndRechecksCachedVersionOnly() async throws {
        let embedded = try await load("embedded")
        let website = try await load("stable")
        let cached = UpdateOffer(version: embedded.version, source: .cached)
        let blocked: () async throws -> UpdateOffer = {
            XCTFail("Unexpected GitHub request")
            throw CheckFailure.offline
        }
        let fromMemory = try await embedded.xmlForReview(github: blocked)
        XCTAssertEqual(fromMemory, Data("<feed/>".utf8))
        let fromWebsite = try await website.xmlForReview(github: blocked)
        XCTAssertNil(fromWebsite)
        let refreshed = try await cached.xmlForReview { embedded }
        XCTAssertEqual(refreshed, fromMemory)
        let fallback = try await cached.xmlForReview { throw CheckFailure.rateLimit }
        XCTAssertNil(fallback)
        for reason in [CheckFailure.authenticationRequired, .proxyConnection, .offline] {
            do {
                _ = try await cached.xmlForReview { throw reason }
                XCTFail("Must stop on authentication or offline")
            } catch { XCTAssertEqual(error as? CheckFailure, reason) }
        }
        do {
            _ = try await cached.xmlForReview { try await self.load("v1.11.0") }
            XCTFail("Should not open a different release")
        } catch { XCTAssertEqual(error as? CheckFailure, .invalidVersion) }
    }

    func testRejectsUntrustedResponsesAndExcessBytes() async {
        for fixture in ["wrongHost", "wrongPath", "redirect", "partial", "rate", "maintenance",
                        "declaredHuge", "streamedHuge"] {
            await assertRejected(fixture)
        }
    }

    func testRequiresBothFlagsAndCanonicalVersionTag() async {
        for fixture in ["draft", "prerelease", "missingDraft", "missingPrerelease", "nullFlag",
                        "stringFlag", "missingTag", "1.2.3", "V1.2.3", "vv1.2.3", "v1.2.3-beta.1",
                        "v1.2.3+build", "v01.2.3", "v1.2.3/download"] {
            await assertRejected(fixture)
        }
    }

    private func assertRejected(_ fixture: String) async {
        do {
            _ = try await load(fixture)
            XCTFail("Accepted GitHub fixture \(fixture)")
        } catch {
            XCTAssertFalse(error is CancellationError, fixture)
            XCTAssertNotEqual((error as? URLError)?.code, .timedOut, fixture)
        }
    }
}

import XCTest
@testable import ScreenBridge

final class UpdateFeedBridgeTests: XCTestCase {
    private static func load(_ url: URL, method: String = "GET") async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        config.timeoutIntervalForResource = 3
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = method
        let (data, response) = try await session.data(for: request)
        return (data, try XCTUnwrap(response as? HTTPURLResponse))
    }

    @MainActor
    func testOnlyTheOriginalFeedIsAvailableAndOnlyDuringTheSession() async throws {
        let xml = Data("<rss/>\n<!-- sparkle-signatures:\nfixture\n-->\n".utf8)
        let bridge = try UpdateFeedBridge(feed: xml)
        defer { bridge.stop() }
        let url = try await bridge.start()
        XCTAssertEqual(url.host, "127.0.0.1")
        XCTAssertGreaterThan(try XCTUnwrap(url.port), 0)
        XCTAssertEqual(url.lastPathComponent, "appcast.xml")
        XCTAssertNotNil(UUID(uuidString: url.deletingLastPathComponent().lastPathComponent))

        let (data, response) = try await Self.load(url.appending(queryItems: [URLQueryItem(name: "t", value: "1")]))
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(response.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertEqual(response.mimeType, "application/xml")
        XCTAssertEqual(data, xml)
        let (head, metadata) = try await Self.load(url, method: "HEAD")
        XCTAssertEqual(metadata.statusCode, 200)
        XCTAssertEqual(metadata.expectedContentLength, Int64(xml.count))
        XCTAssertTrue(head.isEmpty)

        let root = url.deletingLastPathComponent().deletingLastPathComponent()
        for (target, method) in [(root.appendingPathComponent("appcast.xml"), "GET"),
                                 (url.appendingPathComponent("other.zip"), "GET"), (url, "POST")] {
            let (body, result) = try await Self.load(target, method: method)
            XCTAssertEqual(result.statusCode, 404)
            XCTAssertTrue(body.isEmpty)
        }
        bridge.stop()
        do {
            _ = try await Self.load(url)
            XCTFail("A stopped bridge must not serve the feed")
        } catch is URLError {}
    }

    @MainActor
    func testLimitAndIndependentSessions() async throws {
        XCTAssertThrowsError(try UpdateFeedBridge(feed: Data()))
        XCTAssertThrowsError(try UpdateFeedBridge(feed: Data(count: 16_385)))
        let xml = Data(repeating: 65, count: 16_384)
        let first = try UpdateFeedBridge(feed: xml)
        let second = try UpdateFeedBridge(feed: Data([66]))
        defer { first.stop(); second.stop() }
        let a = try await first.start()
        let b = try await second.start()
        XCTAssertNotEqual(a.path, b.path)
        XCTAssertNotEqual(a.port, b.port)
        async let one = Self.load(a)
        async let two = Self.load(b)
        let (responseA, responseB) = try await (one, two)
        XCTAssertEqual(responseA.0, xml)
        XCTAssertEqual(responseB.0, Data([66]))
    }

    @MainActor
    func testCancellationAndSecondStart() async throws {
        let first = try UpdateFeedBridge(feed: Data([1]))
        let second = try UpdateFeedBridge(feed: Data([2]))
        defer { first.stop(); second.stop() }
        let task = Task { @MainActor in try await first.start() }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled startup must not provide a URL")
        } catch is CancellationError {}
        let url = try await second.start()
        do {
            _ = try await second.start()
            XCTFail("Each session starts exactly once")
        } catch is URLError {}
        let (data, _) = try await Self.load(url)
        XCTAssertEqual(data, Data([2]))
    }
}

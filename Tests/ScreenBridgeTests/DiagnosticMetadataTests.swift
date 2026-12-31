import CryptoKit
import Foundation
import XCTest
#if canImport(ScreenBridge)
@testable import ScreenBridge
#else
@testable import DaemonSitterCore
@testable import DaemonSitterUI
#endif

/// Temporary .bundle metadata reaches the real report writer or frozen preview.
/// Every input is synthetic. Failure messages include only the scenario ID.
final class DiagnosticMetadataTests: XCTestCase {
    private struct Cases: Decodable {
        struct Row: Decodable {
            let id: String
            let version, build: String?
            let keepVersion, keepBuild: Bool
        }
        let schemaVersion: Int
        let diagnosticMetadata: [Row]
    }

    private func bundle(_ root: URL, _ fields: [String: Any]) throws -> Bundle {
        let path = root.appendingPathComponent(UUID().uuidString + ".bundle")
        let contents = path.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var info = fields
        info["CFBundleIdentifier"] = "org.example.fixture." + UUID().uuidString
        info["CFBundlePackageType"] = "BNDL"
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return try XCTUnwrap(Bundle(url: path))
    }

    @MainActor func testDiagnosticMetadata() async throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "cases.v4", withExtension: "json"))
        let raw = try Data(contentsOf: file)
        let digest = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "c1104093d4b8757e0611be4021ed1b6d44505b810184d549fe088645734a98ca")
        let cases = try JSONDecoder().decode(Cases.self, from: raw)
        XCTAssertEqual(cases.schemaVersion, 4)
        XCTAssertEqual(cases.diagnosticMetadata.count, 21)
        XCTAssertEqual(Set(cases.diagnosticMetadata.map(\.id)).count, 21)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for row in cases.diagnosticMetadata {
            var input: [String: Any] = [:]
            input["CFBundleShortVersionString"] = row.version
            input["CFBundleVersion"] = row.build
            let metadata = try bundle(root, input)
            XCTAssertEqual(metadata.infoDictionary?["CFBundleShortVersionString"] as? String, row.version)
            XCTAssertEqual(metadata.infoDictionary?["CFBundleVersion"] as? String, row.build)
            let version = row.keepVersion ? try XCTUnwrap(row.version) : "dev"
            let build = row.keepBuild ? row.build : nil
            #if canImport(ScreenBridge)
            let output = DiagnosticLog(folder: root.appendingPathComponent("logs"), bundle: metadata)
            XCTAssertNotNil(output.begin())
            let bytes = try DiagnosticCases.privateFile(at: output.finish())
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            XCTAssertTrue(json["version"] as? String == version, "metadata version " + row.id)
            XCTAssertTrue(json["build"] as? String == (build ?? "unknown"), "metadata build " + row.id)
            XCTAssertTrue(json["commit"] as? String == "unknown", "missing revision " + row.id)
            #else
            for lang in [Lang.zh, .en] {
                let engine = FakeEngine(ReportFixtures.quiet(lang: lang))
                try engine.perform(.setLang(lang))
                let model = AppModel(engine: engine, notifier: RecordingNotifier(), preferences: MemoryPreferences())
                await model.refresh()
                let document = DiagnosticDocument(model: model, scan: nil, bundle: metadata)
                let boundary = try XCTUnwrap(document.report.range(of: "\n\n{"))
                let header = "DaemonSitter " + version + (build.map { " (" + $0 + ")" } ?? "")
                let expected = header + "\n" + L10n.text(.diagnosticSystem, lang)
                XCTAssertTrue(document.report[..<boundary.lowerBound] == expected,
                              "metadata preview \(lang) " + row.id)
                let json = Data(document.report[document.report.index(before: boundary.upperBound)...].utf8)
                let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
                XCTAssertEqual(fields["schema"] as? Int, 1)
                XCTAssertNil(fields["version"])
                XCTAssertNil(fields["build"])
            }
            #endif
        }
    }

    #if canImport(ScreenBridge)
    @MainActor func testDiagnosticRevision() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sha1 = String(repeating: "0a", count: 20)
        let sha256 = String(repeating: "9f", count: 32)
        for (value, expected) in [(sha1, sha1), (sha256, sha256), ("dirty", "dirty"), ("unknown", "unknown"),
                                  ("dirty\nexample.invalid", "unknown"), ("x" + sha1, "unknown"),
                                  (sha1.uppercased(), "unknown"), (String(sha1.dropLast()), "unknown"),
                                  ("z" + String(sha1.dropFirst()), "unknown")] {
            let metadata = try bundle(root, ["ScreenBridgeCommit": value])
            let output = DiagnosticLog(folder: root.appendingPathComponent("logs"), bundle: metadata)
            XCTAssertNotNil(output.begin())
            let bytes = try DiagnosticCases.privateFile(at: output.finish())
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            XCTAssertTrue(json["commit"] as? String == expected, "metadata commit")
        }
    }
    #endif
}

import CryptoKit
import Foundation

/// Test support only. Each consumer owns its report format and allowed fields.
struct DiagnosticCases: Decodable {
    struct Row: Decodable {
        let id, input: String
        let forbidden: [String]
    }

    enum Failure: Error, Equatable {
        case fixture, invalidReport, filePermissions
        case disclosed(String)  // Case ID only. Never include the report.
    }

    private let schemaVersion: Int
    private let sourceSHA256: String
    let diagnosticExport: [Row]

    static func load(_ url: URL?) throws -> Self {
        guard let url else { throw Failure.fixture }
        let data = try Data(contentsOf: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == "5b1b4c24a8c05c597261d0c171aa9d364d2b8118b6dd2bf1fb5159b897bb4c87" else {
            throw Failure.fixture
        }
        let cases = try JSONDecoder().decode(Self.self, from: data)
        guard cases.schemaVersion == 2, cases.sourceSHA256 == "a2e822227af116dea102bb5745c8f7c7244742b5983818a104eccb436195b794",
              cases.diagnosticExport.count == 7 else { throw Failure.fixture }
        return cases
    }

    /// Check any human-readable summary and the decoded keys and values.
    /// JSON escaping must not hide a marker. Return the real fields for local assertions.
    func check(json: Data, summary: String = "") throws -> [String: Any] {
        guard !json.contains(0), String(data: json, encoding: .utf8) != nil,
              let fields = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw Failure.invalidReport
        }
        func inspect(_ value: String) throws {
            // Search for consecutive scalars even when the next scalar joins the
            // last character. Keep canonical equivalence for non-ASCII markers.
            let folded = value.lowercased().decomposedStringWithCanonicalMapping
            for row in diagnosticExport {
                for marker in row.forbidden {
                    if folded.range(of: marker.decomposedStringWithCanonicalMapping, options: .literal) != nil {
                        throw Failure.disclosed(row.id)
                    }
                }
            }
        }
        try inspect(summary)
        // A dictionary can drop an entire subtree when a key repeats. Check
        // every string token in the validated UTF-8 input, including escapes.
        let decoder = JSONDecoder()
        var opening: Data.Index?
        var escaped = false
        for i in json.indices {
            if escaped { escaped = false; continue }
            if json[i] == 0x5c, opening != nil { escaped = true; continue }
            guard json[i] == 0x22 else { continue }
            guard let start = opening else { opening = i; continue }
            guard let value = try? decoder.decode(String.self, from: json[start...i]) else {
                throw Failure.invalidReport
            }
            try inspect(value)
            opening = nil
        }
        guard opening == nil else { throw Failure.invalidReport }
        return fields
    }

    static func privateFile(at file: URL) throws -> Data {
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              attrs[.posixPermissions] as? Int == 0o600,
              attrs[.ownerAccountID] as? UInt32 == geteuid() else { throw Failure.filePermissions }
        return try Data(contentsOf: file)
    }
}

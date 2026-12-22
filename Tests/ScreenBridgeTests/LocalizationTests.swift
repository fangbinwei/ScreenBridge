import XCTest
import BridgeCore
@testable import ScreenBridge

final class LocalizationTests: XCTestCase {
    private func messages(_ language: String) throws -> [String: String] {
        let path = try XCTUnwrap(Localization.bundle.url(forResource: "Localizable", withExtension: "strings",
                                                         subdirectory: nil, localization: language))
        XCTAssertEqual(path.deletingLastPathComponent().lastPathComponent.lowercased(), language.lowercased() + ".lproj")
        let data = try Data(contentsOf: path)
        let strings = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(strings as? [String: String])
    }

    func testTranslationsAndPlaceholders() throws {
        let english = try messages("en")
        let chinese = try messages("zh-Hans")
        XCTAssertEqual(Set(english.keys), Set(chinese.keys))
        XCTAssertEqual(english["tab.displays"], "Displays")
        XCTAssertEqual(chinese["tab.displays"], "跨屏")
        for issue in RoutingIssue.allCases {
            XCTAssertNotNil(english["validation." + issue.rawValue])
        }
        for (key, text) in english {
            let other = try XCTUnwrap(chinese[key])
            let arguments = text.matches(of: #/%[1-9]\$@/#).map { String($0.output) }.sorted()
            XCTAssertEqual(arguments, other.matches(of: #/%[1-9]\$@/#).map { String($0.output) }.sorted(), key)
            for value in [text, other] {
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, key)
                XCTAssertEqual(value.filter { $0 == "%" }.count, arguments.count, key)
            }
        }
    }

    func testFormatPreservesDisplayNamesAndRegionalNumbers() {
        let name = "Studio 100% %@"
        let label = tr("display.relative", name, "DELL")
        XCTAssertTrue(label.contains(name) && label.contains("DELL"))
        XCTAssertTrue(tr("center.left", "1,5").contains("1,5"))
        var draft = PositionDraft(text: "-1,5")
        XCTAssertEqual(draft.finish(center: 0, locale: Locale(identifier: "en_DE")), -1.5)
    }
}

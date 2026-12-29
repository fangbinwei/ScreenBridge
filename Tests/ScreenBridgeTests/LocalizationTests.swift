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
        for failure in CheckFailure.allCases {
            XCTAssertNotNil(english[failure.messageKey], failure.rawValue)
            XCTAssertNotNil(chinese[failure.messageKey], failure.rawValue)
        }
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
        let name = "Panel 100% %@"
        let label = tr("display.relative", name, "External")
        XCTAssertTrue(label.contains(name) && label.contains("External"))
        XCTAssertTrue(tr("center.left", "1,5").contains("1,5"))
        var draft = PositionDraft(text: "-1,5")
        XCTAssertEqual(draft.finish(center: 0, locale: Locale(identifier: "en_DE")), -1.5)
    }
}

extension LocalizationTests {
    func testCommandLineLanguageSelection() {
        for (languages, title) in [
            (["en-GB"], "Displays"), (["zh-Hans"], "跨屏"), (["zh-Hans-SG"], "跨屏"),
            (["fr", "zh-Hans"], "跨屏"), (["fr"], "Displays"), (["zh-TW"], "Displays")
        ] {
            let bundle = Localization.localizedBundle(for: languages)
            XCTAssertEqual(bundle.localizedString(forKey: "tab.displays", value: nil, table: nil), title,
                           languages.joined(separator: ", "))
        }
    }

    func testCornerActionsWithModifiersAndAlignedPointer() throws {
        for language in ["en", "zh-Hans"] {
            let catalog = try messages(language)
            let format = try XCTUnwrap(catalog["corners.hold"])
            let action = try XCTUnwrap(catalog["action.missionControl"])
            XCTAssertEqual(String(format: format, "⌘", action),
                           language == "en" ? "Mission Control (⌘)" : "调度中心（按住 ⌘）")
            XCTAssertEqual(catalog["diagram.paused"], language == "en" ? "Paused" : "已暂停")
        }
        XCTAssertEqual(DiagramPainter.deviationText(0, vertical: true), tr("delta.aligned"))
        XCTAssertEqual(DiagramPainter.deviationText(-0.04, vertical: false), tr("delta.aligned"))
        XCTAssertNotEqual(DiagramPainter.deviationText(1, vertical: false), tr("delta.aligned"))
    }

    func testEditingLocalizedNegativePositions() {
        for region in ["sv_SE", "fi_FI", "nb_NO"] {
            let locale = Locale(identifier: region)
            let displayed = (-12.5).formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(0...1)))
            var draft = PositionDraft(text: displayed)
            XCTAssertNil(draft.finish(center: -12.5, locale: locale))
            draft.text = String(displayed.dropLast()) + "6"
            XCTAssertEqual(draft.finish(center: -12.5, locale: locale), -12.6)
            draft.text = "−12,5"
            XCTAssertEqual(draft.finish(center: 0, locale: locale), -12.5)
            draft.text = "−-5"
            XCTAssertNil(draft.finish(center: 0, locale: locale))
        }
    }
}

import Foundation

// Installed apps ship flat .lproj folders. Only SwiftPM runs need the generated
// resource bundle, which can refer to a path on the build machine.
enum Localization {
    #if SWIFT_PACKAGE
    static let bundle: Bundle = Bundle.main.bundleURL.pathExtension == "app" ? .main : .module
    #else
    // The standalone live-check harness is compiled directly with swiftc.
    static let bundle = Bundle(url: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Resources")) ?? .main
    #endif

    // A command-line executable has no localizations in its main bundle.
    // Select the language explicitly there so it doesn't force all secondary
    // bundles to English. Installed apps use macOS's per-app language selection.
    static let strings = bundle === Bundle.main ? bundle : localizedBundle(for: Locale.preferredLanguages)

    static func localizedBundle(for preferences: [String]) -> Bundle {
        // The first available language is the fallback when no preference matches.
        let languages = ["en"] + bundle.localizations.filter { $0 != "en" }
        let matches = Bundle.preferredLocalizations(from: languages, forPreferences: preferences)
        guard let language = matches.first,
              let url = bundle.url(forResource: language, withExtension: "lproj"),
              let selected = Bundle(url: url) else { return bundle }
        return selected
    }
}

/// Arguments are display names, labels or numbers formatted in the user's region.
/// Translators can reorder them using positional %@ placeholders.
func tr(_ key: String, _ arguments: String...) -> String {
    let format = Localization.strings.localizedString(forKey: key, value: nil, table: nil)
    guard !arguments.isEmpty else { return format }
    return String(format: format, locale: .current, arguments: arguments)
}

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
}

/// Arguments are display names, labels or numbers formatted in the user's region.
/// Translators can reorder them using positional %@ placeholders.
func tr(_ key: String, _ arguments: String...) -> String {
    let format = Localization.bundle.localizedString(forKey: key, value: nil, table: nil)
    guard !arguments.isEmpty else { return format }
    return String(format: format, locale: .current, arguments: arguments)
}

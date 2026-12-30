// Disposable test application, never part of ScreenBridge. The only input is
// a local, signed test feed. This driver substitutes for the two user clicks.
import AppKit
import Sparkle

@main
@MainActor
final class UpdateFixture: NSObject, NSApplicationDelegate, SPUUpdaterDelegate, SPUUserDriver {
    private var updater: SPUUpdater!
    private var bridge: UpdateFeedBridge?
    private var localFeed: URL?
    private static let root = Bundle.main.bundleURL.deletingLastPathComponent()

    private static func report(_ message: String) {
        let url = root.appendingPathComponent("result")
        do {
            let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            try (old + message + "\n").write(to: url, atomically: true, encoding: .utf8)
        } catch { exit(2) }
    }

    static func main() {
        guard Bundle.main.bundleIdentifier?.hasPrefix("local.upgradefixture.") == true,
              let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              URL(string: feed)?.host == "127.0.0.1",
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { exit(2) }
        report("started " + build)
        if build == "2" { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let delegate = UpdateFixture()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                if Self.root.lastPathComponent.hasPrefix("bridge-") {
                    let xml = try Data(contentsOf: Self.root.appendingPathComponent("appcast.xml"))
                    let source = try UpdateFeedBridge(feed: xml)
                    bridge = source
                    localFeed = try await source.start()
                }
                updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
                try updater.start()
                guard updater.canCheckForUpdates else { fail(URLError(.cannotLoadFromNetwork)) }
                updater.checkForUpdates()
            } catch { fail(error) }
        }
    }

    func feedURLString(for updater: SPUUpdater) -> String? { localFeed?.absoluteString }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        bridge?.stop()
        bridge = nil
    }

    private func fail(_ error: Error) -> Never {
        let ns = error as NSError
        var errors = [ns]
        while let cause = errors.last?.userInfo[NSUnderlyingErrorKey] as? NSError, errors.count < 8 {
            errors.append(cause)
        }
        let codes = errors.map { "\($0.domain):\($0.code)" }
        Self.report("rejected " + codes.joined(separator: " "))
        exit(1)
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        Self.report("unexpected automatic check")
        exit(1)
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard state.userInitiated, item.signingValidationStatus == .succeeded,
              item.installationType == "application", item.displayVersionString == "1.1.0",
              item.fileURL?.host == "127.0.0.1", item.versionString == "2" else {
            Self.report("unexpected feed")
            exit(1)
        }
        Self.report("approved")
        reply(.install)
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        Self.report("ready")
        reply(.install)
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) { fail(error) }
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) { fail(error) }
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) { fail(error) }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() { Self.report("extracting") }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func dismissUpdateInstallation() {}
}

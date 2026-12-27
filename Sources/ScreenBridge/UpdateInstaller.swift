import Foundation
import Sparkle

/// The JSON check is a hint. Only a matching signed appcast can start a download.
extension ReleaseVersion {
    var archiveURL: URL {
        URL(string: "https://github.com/\(UpdateFeed.repository)/releases/download/v\(number)/ScreenBridge-\(number)-universal.zip")!
    }

    func accepts(displayVersion: String, build: String, installedBuild: Int, url: URL?,
                 signed: Bool, installationType: String) -> Bool {
        guard signed, installationType == "application", displayVersion == number,
              let next = Int(build), next > installedBuild, String(next) == build,
              url?.absoluteString == archiveURL.absoluteString else { return false }
        return true
    }
}

enum UpdateOutcome { case dismissed, skipped, failed }

@MainActor
protocol UpdateInstalling: AnyObject {
    func present(_ version: ReleaseVersion, completion: @escaping (UpdateOutcome) -> Void) throws
}

/// Created only for the release app. Leave Sparkle dormant until the user opens
/// an update, so it never schedules a second check or downloads silently.
@MainActor
final class UpdateInstaller: NSObject, UpdateInstalling, SPUUpdaterDelegate {
    private static let feed = "https://screenbridge.nicelittle.app/appcast.xml"
    private let build: Int
    private var updater: SPUUpdater?
    private var expected: ReleaseVersion?
    private var completion: ((UpdateOutcome) -> Void)?
    private var skipped = false

    init?(bundle: Bundle = .main) {
        guard bundle.bundleIdentifier == AppEdition.releaseID,
              let info = bundle.infoDictionary,
              info["ScreenBridgeRepository"] as? String == UpdateFeed.repository,
              info["SUFeedURL"] as? String == Self.feed,
              info["SURequireSignedFeed"] as? Bool == true,
              info["SURequireFeedBundleIdentifier"] as? Bool == true,
              info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
              info["SUAllowsAutomaticUpdates"] as? Bool == false,
              info["SUEnableAutomaticChecks"] as? Bool == false,
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              let number = info["CFBundleVersion"] as? String, let build = Int(number), build > 0 else { return nil }
        self.build = build
        super.init()
    }

    func present(_ version: ReleaseVersion, completion: @escaping (UpdateOutcome) -> Void) throws {
        if updater == nil {
            let driver = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
            let instance = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
            instance.userAgentString = "ScreenBridge"
            try instance.start()
            updater = instance
        }
        guard let updater, updater.canCheckForUpdates, expected == nil else { throw URLError(.cannotLoadFromNetwork) }
        expected = version
        skipped = false
        self.completion = completion
        updater.checkForUpdates()
    }

    func feedURLString(for updater: SPUUpdater) -> String? { Self.feed }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updates, expected != nil else { throw URLError(.cancelled) }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updates, let expected,
              expected.accepts(displayVersion: item.displayVersionString, build: item.versionString,
                               installedBuild: build, url: item.fileURL,
                               signed: item.signingValidationStatus == .succeeded,
                               installationType: item.installationType) else {
            throw NSError(domain: "ScreenBridge.Update", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: tr("updates.mismatch")])
        }
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip { skipped = true }
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        guard updateCheck == .updates, let complete = completion else { return }
        expected = nil
        completion = nil
        complete(skipped ? .skipped : (error == nil ? .dismissed : .failed))
    }
}

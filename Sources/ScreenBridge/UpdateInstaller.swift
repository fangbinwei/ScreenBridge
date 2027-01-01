import AppSparkle
import Foundation
import Sparkle

/// Neither version source controls the download URL. Require a matching signed appcast.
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

extension UpdateOffer {
    /// Never persist a signed feed alongside the badge. On relaunch, reacquire
    /// the current release before opening Sparkle and require the same version.
    func xmlForReview(github: () async throws -> UpdateOffer = UpdateFeed.fetchGitHub) async throws -> Data? {
        switch source {
        case .github(let data): return data
        case .website: return nil
        case .cached:
            let fresh: UpdateOffer
            do { fresh = try await github() }
            catch {
                guard CheckFailure.reason(for: error)?.allowsFallback == true else { throw error }
                return nil // The website's signed feed must still match the cached version.
            }
            guard fresh.version == version else { throw CheckFailure.invalidVersion }
            if case .github(let data) = fresh.source { return data }
            return nil
        }
    }
}

enum UpdateOutcome: Equatable, SparkleUpdateResult {
    case dismissed, skipped, staged, failed, releaseChanged

    static func outcome(for choice: SPUUserUpdateChoice, stage: SPUUserUpdateStage) -> Self {
        selection(choice, stage: stage)
    }
}

/// Sparkle may resume an older item while the app is offering a newer release.
protocol UpdateItem {
    var displayVersionString: String { get }
    var versionString: String { get }
    var fileURL: URL? { get }
    var signingValidationStatus: SPUAppcastSigningValidationStatus { get }
    var installationType: String { get }
}

extension SUAppcastItem: UpdateItem {}

private extension UpdateItem {
    func matches(_ expected: ReleaseVersion?, installedBuild: Int) -> Bool {
        guard let expected else { return false }
        return expected.accepts(displayVersion: displayVersionString, build: versionString,
                                installedBuild: installedBuild, url: fileURL,
                                signed: signingValidationStatus == .succeeded,
                                installationType: installationType)
    }
}

extension SparkleUpdateCycle where Result == UpdateOutcome {
    func recordFound(_ choice: SPUUserUpdateChoice, stage: SPUUserUpdateStage, item: any UpdateItem,
                     expected: ReleaseVersion?, installedBuild: Int) {
        record(choice, stage: stage, matchesExpected: item.matches(expected, installedBuild: installedBuild))
    }
}

@MainActor
protocol UpdateInstalling: AnyObject {
    func present(_ offer: UpdateOffer, completion: @escaping (UpdateOutcome) -> Void) throws
    func focus()
}

/// Created only for the release app. Leave Sparkle dormant until the user opens
/// an update, so it never schedules a second check or downloads silently.
@MainActor
final class UpdateInstaller: NSObject, UpdateInstalling, SPUUpdaterDelegate {
    private static let feed = "https://screenbridge.nicelittle.app/appcast.xml"
    private let build: Int
    private var updater: SPUUpdater?
    private var userDriver: SparkleUpdateDialog?
    private var bridge: UpdateFeedBridge?
    private var activeFeed: URL?
    private var expected: ReleaseVersion?
    private var completion: ((UpdateOutcome) -> Void)?
    private var cycle: SparkleUpdateCycle<UpdateOutcome>?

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
              info["SUAutomaticallyUpdate"] as? Bool == false,
              info["SUAllowsPackageUpdates"] as? Bool == false,
              info["SUEnableSystemProfiling"] as? Bool == false,
              info["SUSignedFeedFailureExpirationInterval"] as? Int == 0,
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              let number = info["CFBundleVersion"] as? String, let build = Int(number), build > 0 else { return nil }
        self.build = build
        super.init()
    }

    func present(_ offer: UpdateOffer, completion: @escaping (UpdateOutcome) -> Void) throws {
        guard expected == nil else { throw URLError(.cannotLoadFromNetwork) }
        expected = offer.version
        self.completion = completion
        Task { [weak self] in
            guard let self else { return }
            do {
                if let xml = try await offer.xmlForReview(), let local = try await Self.handoff(xml) {
                    bridge = local.bridge
                    activeFeed = local.url
                }
                try openDialog()
            } catch CheckFailure.invalidVersion {
                finish(.releaseChanged)
            } catch {
                finish(.failed)
            }
        }
    }

    /// A machine may disallow local listeners. Fall back to the original HTTPS
    /// feed only during setup, never after Sparkle starts verifying an update.
    static func handoff(_ xml: Data, makeBridge: @MainActor (Data) throws -> UpdateFeedBridge = UpdateFeedBridge.init)
        async throws -> (bridge: UpdateFeedBridge, url: URL)? {
        do {
            let bridge = try makeBridge(xml)
            let url = try await bridge.start()
            return (bridge, url)
        } catch {
            try Task.checkCancellation()
            guard CheckFailure.reason(for: error)?.allowsFallback == true else { throw error }
            return nil
        }
    }

    private func openDialog() throws {
        if updater == nil {
            let driver = SparkleUpdateDialog(hostBundle: .main, delegate: nil)
            let instance = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
            instance.userAgentString = "ScreenBridge"
            try instance.start()
            updater = instance
            userDriver = driver
        }
        guard let updater, let userDriver, updater.canCheckForUpdates else { throw URLError(.cannotLoadFromNetwork) }
        let current = SparkleUpdateCycle<UpdateOutcome>()
        cycle = current
        userDriver.readyChoice = current.recordReady
        updater.checkForUpdates()
    }

    func focus() {
        userDriver?.showUpdateInFocus()
    }

    func feedURLString(for updater: SPUUpdater) -> String? { activeFeed?.absoluteString ?? Self.feed }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updates, expected != nil else { throw URLError(.cancelled) }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        bridge?.stop()
        bridge = nil
        guard updateCheck == .updates, item.matches(expected, installedBuild: build) else {
            throw NSError(domain: "ScreenBridge.Update", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: tr("updates.mismatch")])
        }
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        cycle?.recordFound(choice, stage: state.stage, item: item, expected: expected, installedBuild: build)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        guard let result = cycle?.finish(updateCheck, error: error) else { return }
        finish(result)
    }

    private func finish(_ result: UpdateOutcome) {
        cycle = nil
        userDriver?.readyChoice = nil
        bridge?.stop()
        bridge = nil
        activeFeed = nil
        expected = nil
        let complete = completion
        completion = nil
        complete?(result)
    }
}

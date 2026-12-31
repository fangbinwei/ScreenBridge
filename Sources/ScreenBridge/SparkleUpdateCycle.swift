// SPDX-License-Identifier: Apache-2.0
// Optional macOS source adapter. Compile in the app target with Sparkle 2 and UpdatePolicy.
import Sparkle
import UpdatePolicy

/// The host can keep additional results for its own channel and preparation failures.
protocol SparkleUpdateResult {
    static var dismissed: Self { get }
    static var skipped: Self { get }
    static var staged: Self { get }
    static var failed: Self { get }
}

extension SparkleUpdateResult {
    // Legacy stage-only mapping. At .installing it describes the final ready prompt.
    static func selection(_ choice: SPUUserUpdateChoice, stage: SPUUserUpdateStage) -> Self {
        let action: UpdateChoice
        switch choice {
        case .skip: action = .skip
        case .dismiss: action = .dismiss
        default: return .dismissed // Install and future responses do not imply deferred installation.
        }
        switch action.effect(installing: stage == .installing) {
        case .skipped: return .skipped
        case .dismissed: return .dismissed
        case .staged: return .staged
        }
    }
}

/// Create one per manual check. The host serializes checks and owns cleanup.
@MainActor
final class SparkleUpdateCycle<Result: SparkleUpdateResult> {
    private var pending: Result? = .dismissed

    // The update-found prompt can resume a prior installation. Its skip always
    // refers to the displayed item, which can differ from the host's current offer.
    func record(_ choice: SPUUserUpdateChoice, stage: SPUUserUpdateStage, matchesExpected: Bool) {
        guard pending != nil else { return }
        if choice == .skip {
            pending = matchesExpected ? .skipped : .dismissed
        } else {
            pending = .selection(choice, stage: stage)
        }
    }

    func recordReady(_ choice: SPUUserUpdateChoice) {
        guard pending != nil else { return }
        pending = .selection(choice, stage: .installing)
    }

    func finish(_ check: SPUUpdateCheck, error: Error?) -> Result? {
        guard check == .updates, let result = pending else { return nil }
        pending = nil
        return error == nil ? result : .failed
    }
}

/// The final install-and-relaunch response only passes through the user driver.
@MainActor
final class SparkleUpdateDialog: SPUStandardUserDriver {
    var readyChoice: ((SPUUserUpdateChoice) -> Void)?

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        super.showReady(toInstallAndRelaunch: Self.forward(readyChoice, reply: reply))
    }

    // Snapshot the observer when showing the prompt. A late response belongs to that cycle.
    static func forward(
        _ observe: ((SPUUserUpdateChoice) -> Void)?, reply: @escaping (SPUUserUpdateChoice) -> Void
    ) -> (SPUUserUpdateChoice) -> Void {
        { choice in
            observe?(choice)
            reply(choice)
        }
    }
}

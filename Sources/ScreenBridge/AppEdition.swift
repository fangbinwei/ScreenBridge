import Foundation
import BridgeCore

enum AppEdition {
    static let releaseID = "local.screenbridge.app"
    static let devID = releaseID + ".dev"
    static let isDev = Bundle.main.bundleIdentifier == devID
    static let name = isDev ? "ScreenBridge Dev" : "ScreenBridge"

    // Snapshot only calibration on the first Dev launch. Never import startup,
    // pending display transactions, update preferences or hot corner actions.
    static func seedCalibration(into dev: AppPreferences, from release: Data?) {
        guard dev.object(forKey: "configuration") == nil,
              !dev.bool(forKey: "dev.calibrationInitialized") else { return }
        if let data = release, BridgeConfiguration.readable(data) {
            let saved = BridgeConfiguration.load(data)
            var copy = BridgeConfiguration()
            copy.sizes = saved.sizes
            copy.pairs = saved.pairs
            copy.correctCursor = saved.correctCursor
            copy.crossBeyond = saved.crossBeyond
            if let encoded = try? JSONEncoder().encode(copy) {
                dev.set(encoded, forKey: "configuration")
            }
        }
        dev.set(true, forKey: "dev.calibrationInitialized")
    }
}

/// Hold this descriptor for the lifetime of the UI, including while paused.
/// The kernel releases the lock on exit, even after an interrupted test.
final class SessionLock {
    private let fd: Int32

    init?(url: URL = FileManager.default.temporaryDirectory.appendingPathComponent(AppEdition.releaseID + ".lock")) {
        let file = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return nil }
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else {
            close(file)
            return nil
        }
        fd = file
    }

    deinit { close(fd) }
}

import Foundation

/// Tests and layout rehearsals use a fresh dictionary. They never open a
/// UserDefaults suite, even briefly (empty suites can leave plist files).
final class AppPreferences {
    static let standard = AppPreferences(persistent: .standard)
    private let persistent: UserDefaults?
    private var memory: [String: Any] = [:]
    private(set) var cleared = false

    init() { persistent = nil }
    private init(persistent: UserDefaults) { self.persistent = persistent }

    func rehearsalCopy() -> AppPreferences {
        let copy = AppPreferences()
        for key in ["configuration", "settingsPane", "showMenuBarIcon", "resumeOnLaunch", "arrangement.confirmed"] {
            copy.memory[key] = object(forKey: key)
        }
        return copy
    }

    func object(forKey key: String) -> Any? {
        guard !cleared else { return nil }
        return persistent?.object(forKey: key) ?? memory[key]
    }
    func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    func integer(forKey key: String) -> Int { object(forKey: key) as? Int ?? 0 }
    func string(forKey key: String) -> String? { object(forKey: key) as? String }
    func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    func data(forKey key: String) -> Data? { object(forKey: key) as? Data }

    func set(_ value: Any?, forKey key: String) {
        // Window and async callbacks can still arrive during termination.
        guard !cleared else { return }
        if let persistent { persistent.set(value, forKey: key) }
        else { memory[key] = value }
    }
    func removeObject(forKey key: String) { set(nil, forKey: key) }
    func synchronize() -> Bool { persistent?.synchronize() ?? true }

    static func cleanupDomains(for id: String?) -> [String] {
        switch id {
        case AppEdition.releaseID:
            // Before Dev existed, rehearsals used a fixed domain instead of the process name.
            return [AppEdition.releaseID, "ScreenBridge.screenbridge.rehearsal", "local.screenbridge.app.rehearsal"]
        case AppEdition.devID: return [AppEdition.devID, "ScreenBridgeDev.screenbridge.rehearsal"]
        default: return []
        }
    }

    var canClear: Bool {
        !cleared && (persistent == nil || !Self.cleanupDomains(for: Bundle.main.bundleIdentifier).isEmpty)
    }

    /// Never follow a redirected cache directory or remove a sibling cache.
    static func clearUpdateCache(in caches: URL) throws {
        let fm = FileManager.default
        var folder = caches
        for component in [AppEdition.releaseID, "org.sparkle-project.Sparkle"] {
            folder.appendPathComponent(component, isDirectory: true)
            do {
                guard try fm.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory
                else { throw CocoaError(.fileWriteNoPermission) }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return
            }
        }
        try fm.removeItem(at: folder)
    }

    func clearForExit() throws {
        guard canClear else { throw CocoaError(.fileWriteNoPermission) }
        if let persistent {
            if Bundle.main.bundleIdentifier == AppEdition.releaseID,
               let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                try Self.clearUpdateCache(in: caches)
            }
            for domain in Self.cleanupDomains(for: Bundle.main.bundleIdentifier) {
                if persistent.persistentDomain(forName: domain)?.isEmpty == false {
                    persistent.removePersistentDomain(forName: domain)
                }
            }
            guard persistent.synchronize() else { throw CocoaError(.fileWriteUnknown) }
        }
        memory.removeAll()
        cleared = true
    }
}

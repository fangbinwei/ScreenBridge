import Darwin
import DiagnosticPolicy
import Foundation

/// One explicitly requested recording, independent of pointer-session restarts.
/// The event thread never touches the filesystem or waits for disk I/O.
final class DiagnosticLog {
    // Keep only counts and switches. Display names, IDs and geometry stay out of the log.
    struct State: Encodable {
        let accessibilityGranted, tracking, waitingForDisplays: Bool
        let displayCount, linkCount: Int
        let positionCorrection, crossBeyond: Bool
    }

    struct Summary: Encodable {
        let version, build, commit: String

        init(bundle: Bundle) {
            let metadata = DiagnosticMetadata(
                version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            )
            version = metadata.version ?? "dev"
            build = metadata.build ?? "unknown"
            let revision = bundle.object(forInfoDictionaryKey: "ScreenBridgeCommit") as? String
            if let revision, revision == "dirty" || revision.wholeMatch(of: #/(?:[0-9a-f]{40}|[0-9a-f]{64})/#) != nil {
                commit = revision
            } else {
                commit = "unknown"
            }
        }

        let edition = AppEdition.name
        let macOS = ProcessInfo.processInfo.operatingSystemVersionString
        var initialState: State?
        var finalState: State?
        let startedAt = Date()
        let tapLocation = "hid"
        var endedAt: Date?
        var trackingSessions = 0
        var positionCorrection = false
        var mouseEvents = 0, corrections = 0, holds = 0, staleEvents = 0
        var timeoutRecoveries = 0, buttonResyncs = 0, configurationUpdates = 0
        var convertedTimestamps = 0, unknownTimestamps = 0, pointerPlacements = 0
        var cornerBarrierHolds = 0, releasedCrossings = 0
        var cornerActivations = 0, beyondDisabled = 0, resistanceHolds = 0
        var maxCallbackMS = 0.0
        var failed = false
        var failureReason = ""
        var lastManualUpdateFailure: CheckFailure?
        var lastManualGitHubFailure: CheckFailure?
        var lastManualWebsiteFailure: CheckFailure?
    }

    final class Recording {
        private let lock = NSLock()
        private var summary: Summary

        private var closed = false

        fileprivate init(bundle: Bundle) { summary = Summary(bundle: bundle) }

        func record(_ edit: (inout Summary) -> Void) {
            lock.withLock { if !closed { edit(&summary) } }
        }

        fileprivate func snapshot() -> Summary {
            lock.withLock { summary }
        }

        fileprivate func close() {
            lock.withLock { closed = true }
        }
    }

    private let bundle: Bundle
    private let folder: URL
    private let fileName = "last-session.json"
    var fileURL: URL { folder.appendingPathComponent(fileName) }
    private let lock = NSLock()
    private var recording: Recording?
    var current: Recording? { lock.withLock { recording } }
    var isEnabled: Bool { current != nil }

    init(folder: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs").appendingPathComponent(AppEdition.name), bundle: Bundle = .main) {
        self.bundle = bundle
        self.folder = folder
    }

    func begin() -> Recording? {
        lock.withLock {
            guard recording == nil else { return nil }
            recording = Recording(bundle: bundle)
            return recording
        }
    }

    /// On failure, keep the in-memory recording available for a retry.
    func finish() throws -> URL {
        try lock.withLock {
            guard let recording else { throw CocoaError(.fileNoSuchFile) }
            var snapshot = recording.snapshot()
            snapshot.endedAt = Date()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try withFolder(create: true) { _, dir in
                if let existing = try info(dir, fileName), !regular(existing) { throw POSIXError(.EINVAL) }
                // Write and replace relative to the open directory. A link or a
                // concurrent rename cannot redirect the write to another file.
                let temporary = ".last-session-\(UUID().uuidString).tmp"
                let fd = openat(dir, temporary, O_CREAT | O_EXCL | O_CLOEXEC | O_WRONLY | O_NOFOLLOW, 0o600)
                guard fd >= 0 else { throw systemError() }
                defer { _ = unlinkat(dir, temporary, 0) }
                let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try output.write(contentsOf: data)
                try output.close()
                guard renameat(dir, temporary, dir, fileName) == 0 else { throw systemError() }
            }
            recording.close()
            self.recording = nil
            return fileURL
        }
    }

    /// Discard any open recording, including when cleanup itself fails.
    func clear() throws {
        try lock.withLock {
            recording?.close()
            recording = nil
            try withFolder(create: false) { parent, dir in
                for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                    // Foundation's older atomic writes can leave empty .sb- files.
                    let legacy = name.wholeMatch(of: #/last-session\.json\.sb-[a-fA-F0-9]{8}-[a-zA-Z0-9]{6}/#) != nil
                    let temporary = name.wholeMatch(of: #/\.last-session-[0-9A-F]{8}-(?:[0-9A-F]{4}-){3}[0-9A-F]{12}\.tmp/#) != nil
                    guard name == fileName || legacy || temporary, let item = try info(dir, name) else { continue }
                    guard regular(item) else {
                        if name == fileName { throw POSIXError(.EINVAL) }
                        continue
                    }
                    if legacy && item.st_size != 0 { continue }
                    if unlinkat(dir, name, 0) != 0 && errno != ENOENT { throw systemError() }
                }
                // rmdir cannot remove a symlink or a nonempty directory.
                if unlinkat(parent, folder.lastPathComponent, AT_REMOVEDIR) != 0,
                   errno != ENOTEMPTY && errno != EEXIST && errno != ENOENT { throw systemError() }
            }
        }
    }

    private func withFolder(create: Bool, _ action: (Int32, Int32) throws -> Void) throws {
        let parentURL = folder.deletingLastPathComponent()
        if create { try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true) }
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
        let parent = open(parentURL.path, flags)
        if parent < 0 && !create && errno == ENOENT { return }
        guard parent >= 0 else { throw systemError() }
        defer { close(parent) }
        let name = folder.lastPathComponent
        if create && mkdirat(parent, name, 0o700) != 0 && errno != EEXIST { throw systemError() }
        let dir = openat(parent, name, flags)
        if dir < 0 && !create && errno == ENOENT { return }
        guard dir >= 0 else { throw systemError() }
        defer { close(dir) }
        try action(parent, dir)
    }

    private func info(_ dir: Int32, _ name: String) throws -> stat? {
        var item = stat()
        if fstatat(dir, name, &item, AT_SYMLINK_NOFOLLOW) == 0 { return item }
        if errno == ENOENT { return nil }
        throw systemError()
    }

    private func regular(_ item: stat) -> Bool { item.st_mode & S_IFMT == S_IFREG }
    private func systemError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}

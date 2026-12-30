import Combine
import Foundation
import UpdatePolicy

/// Only stable tags can be published. Keep this grammar in sync with render-site.py.
struct ReleaseVersion: Comparable {
    let number: String
    private let components: [Int]

    init?(_ number: String) {
        let fields = number.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3 else { return nil }
        var components: [Int] = []
        for field in fields {
            guard field.utf8.count <= 9, let value = Int(field), value >= 0,
                  String(value) == field else { return nil }
            components.append(value)
        }
        self.number = number
        self.components = components
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }

    // The feed supplies only a version number, never a destination.
    var releaseURL: URL {
        URL(string: "https://github.com")!.appendingPathComponent(UpdateFeed.repository)
            .appendingPathComponent("releases/tag/v" + number)
    }
}

enum UpdateFeed {
    // A fork must set its own release source before enabling update checks.
    static let repository = "fangbinwei/ScreenBridge"
    static let endpoint = URL(string: "https://screenbridge.nicelittle.app/appcast.json")!
    private static let github = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func makeSession(timeout: TimeInterval, wait: Bool) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.waitsForConnectivity = wait
        config.timeoutIntervalForResource = timeout
        return URLSession(configuration: config)
    }

    static func fetch() async throws -> ReleaseVersion {
        let session = makeSession(timeout: 15, wait: true)
        defer { session.invalidateAndCancel() }
        return try await read(from: session)
    }

    static func fetchGitHub() async throws -> ReleaseVersion {
        let session = makeSession(timeout: 6, wait: false)
        defer { session.invalidateAndCancel() }
        return try await readGitHub(from: session)
    }

    static func read(from session: URLSession) async throws -> ReleaseVersion {
        struct Feed: Decodable { let version: String }
        let data = try await readData(from: session, endpoint: endpoint, accept: "application/json", byteLimit: 4096)
        let feed = try JSONDecoder().decode(Feed.self, from: data)
        guard let version = ReleaseVersion(feed.version) else { throw CheckFailure.invalidVersion }
        return version
    }

    /// Only a stable tag is useful here. Ignore asset URLs, descriptions and release links.
    static func readGitHub(from session: URLSession) async throws -> ReleaseVersion {
        struct Release: Decodable {
            let tag_name: String
            let draft, prerelease: Bool
        }
        let data = try await readData(from: session, endpoint: github, accept: "application/vnd.github+json",
                                      byteLimit: 128 * 1024)
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease, release.tag_name.hasPrefix("v"),
              let version = ReleaseVersion(String(release.tag_name.dropFirst())) else {
            throw CheckFailure.invalidVersion
        }
        return version
    }

    private static func readData(from session: URLSession, endpoint: URL, accept: String,
                                 byteLimit: Int) async throws -> Data {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("ScreenBridge", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse, http.url == endpoint else {
            throw CheckFailure.sourceRejected
        }
        switch http.statusCode {
        case 200: break
        case 301, 302, 303, 307, 308: throw CheckFailure.sourceRejected
        case 401, 511: throw CheckFailure.authenticationRequired
        case 407: throw CheckFailure.proxyConnection
        case 429: throw CheckFailure.rateLimit
        case 500...599: throw CheckFailure.server
        default: throw CheckFailure.http
        }
        guard http.expectedContentLength <= byteLimit else { throw CheckFailure.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < byteLimit else { throw CheckFailure.tooLarge }
            data.append(byte)
        }
        return data
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    enum Status: Equatable {
        case idle, checking, checkingGitHub, current, failed(CheckFailure), skipped, installing, staged, installFailed
        case gitHubHint(CheckFailure, ReleaseVersion)
    }
    @Published private(set) var status: Status = .idle {
        didSet {
            if oldValue == .installing && status != .installing { onInstallerClosed?() }
        }
    }
    var onInstallerClosed: (() -> Void)?
    @Published private(set) var automatic: Bool
    @Published private(set) var available: ReleaseVersion? {
        didSet { onAvailabilityChange?() }
    }
    var onAvailabilityChange: (() -> Void)?
    /// Looking up a skipped release manually should not restore its menu badge.
    var showingSkippedVersion: Bool {
        guard let available else { return false }
        return available.number == defaults.string(forKey: "updates.skipped")
    }
    var menuUpdate: ReleaseVersion? { automatic && !showingSkippedVersion ? available : nil }
    let installed: ReleaseVersion?
    let canCheck: Bool
    private let installer: UpdateInstalling?
    /// A manual hint has no path to the installer, badge or persistent update preferences.
    var gitHubHint: ReleaseVersion? {
        guard case .gitHubHint(_, let version) = status else { return nil }
        return version
    }
    var supportsInstallation: Bool { canCheck && installer != nil && gitHubHint == nil }
    var holdsUpdateFiles: Bool { status == .installing || status == .staged }
    private var checking: Bool { status == .checking || status == .checkingGitHub }
    var busy: Bool { checking || holdsUpdateFiles }
    private let defaults: AppPreferences
    private let fetch: () async throws -> ReleaseVersion
    private let fallback: (() async throws -> ReleaseVersion)?
    private let now: () -> Date
    private var timer: Timer?

    /// Bind a recording to the first manual click, even if it joins a background check.
    private final class Attempt {
        var manual = false
        weak var recording: DiagnosticLog.Recording?

        func join(_ recording: DiagnosticLog.Recording?) {
            guard !manual else { return }
            manual = true
            self.recording = recording
        }
    }
    private var request: (attempt: Attempt, task: Task<Void, Never>)?
    private let cadence = UpdateSchedule()

    convenience init(defaults: AppPreferences, rehearsal: Bool = false) {
        self.init(defaults: defaults,
                  version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                  repository: Bundle.main.object(forInfoDictionaryKey: "ScreenBridgeRepository") as? String ?? "",
                  development: AppEdition.isDev || rehearsal,
                  installer: rehearsal ? nil : UpdateInstaller(),
                  fallback: UpdateFeed.fetchGitHub)
    }

    init(defaults: AppPreferences, version: String?,
         repository: String = UpdateFeed.repository, development: Bool = false,
         installer: UpdateInstalling? = nil,
         fallback: (() async throws -> ReleaseVersion)? = nil,
         now: @escaping () -> Date = Date.init,
         fetch: @escaping () async throws -> ReleaseVersion = UpdateFeed.fetch) {
        self.defaults = defaults
        self.installer = installer
        self.now = now
        self.fetch = fetch
        self.fallback = fallback
        installed = version.flatMap(ReleaseVersion.init)
        canCheck = !development && installed != nil && repository.lowercased() == UpdateFeed.repository.lowercased()
        automatic = canCheck && defaults.bool(forKey: "updates.automatic")
        if automatic { restoreNotice() }
    }

    private func restoreNotice() {
        if let installed, let value = defaults.string(forKey: "updates.latest"),
           let cached = ReleaseVersion(value), cached > installed,
           value != defaults.string(forKey: "updates.skipped") {
            available = cached
        }
    }

    deinit {
        timer?.invalidate()
        request?.task.cancel()
    }

    /// Cancel manual checks as well as scheduled checks so a late response cannot
    /// populate the preferences again after the user clears them.
    func stopForExit() {
        timer?.invalidate()
        timer = nil
        request?.task.cancel()
        request = nil
        automatic = false
        if checking { status = .idle }
    }

    func setAutomatic(_ enabled: Bool) {
        guard canCheck, !defaults.cleared, !holdsUpdateFiles, enabled != automatic else { return }
        automatic = enabled
        defaults.set(enabled, forKey: "updates.automatic")
        if enabled {
            if case .failed = status { status = .idle }
            if gitHubHint != nil { status = .idle }
            restoreNotice()
            checkIfDue()
        } else {
            timer?.invalidate()
            timer = nil
            available = nil
            if request?.attempt.manual != true {
                if request != nil { defaults.removeObject(forKey: "updates.lastAttempt") }
                request?.task.cancel()
                request = nil
                status = .idle
            }
        }
    }

    func skip() {
        guard let available, !busy, gitHubHint == nil else { return }
        defaults.set(available.number, forKey: "updates.skipped")
        self.available = nil
        status = .skipped
    }

    /// Only a click in General can reach this path. Sparkle displays the final
    /// confirmation, verifies the archive, and coordinates termination and relaunch.
    func reviewUpdate() {
        if status == .installing { installer?.focus(); return }
        guard supportsInstallation, let installer, !defaults.cleared, !busy,
              let installed, let available, available > installed else { return }
        status = .installing
        do {
            try installer.present(available) { [weak self] result in
                guard let self, !self.defaults.cleared else { return }
                switch result {
                case .skipped:
                    self.status = .idle
                    self.skip()
                case .dismissed: self.status = .idle
                case .staged: self.status = .staged
                case .failed: self.status = .installFailed
                }
            }
        } catch {
            status = .installFailed
        }
    }

    /// One timer, also for apps that stay open for days. A sleeping Mac runs
    /// an overdue timer when its main run loop resumes.
    @discardableResult
    func checkIfDue() -> Task<Void, Never>? {
        guard automatic, installed != nil else { return nil }
        if holdsUpdateFiles { schedule(after: cadence.retryInterval); return nil }
        let last = defaults.object(forKey: "updates.lastAttempt") as? Date
        let delay = cadence.remainingDelay(elapsedSeconds: last.map { now().timeIntervalSince($0) },
                                           retry: defaults.bool(forKey: "updates.retry"))
        if delay > 0 {
            schedule(after: delay)
            return nil
        }
        return start(manually: false)
    }

    private func schedule(after interval: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
    }

    @discardableResult
    func checkNow(recording: DiagnosticLog.Recording? = nil) -> Task<Void, Never>? {
        start(manually: true, recording: recording)
    }

    private func start(manually: Bool, recording: DiagnosticLog.Recording? = nil) -> Task<Void, Never>? {
        guard !defaults.cleared, canCheck, !holdsUpdateFiles, let installed else { return nil }
        if let request, !request.task.isCancelled {
            if manually { request.attempt.join(recording) }
            // Automatic checks may have just been enabled during a manual one.
            // A clock rollback can make it due immediately, with no timer yet.
            if automatic && timer?.isValid != true { schedule(after: cadence.retryInterval) }
            return request.task
        }
        let attempt = Attempt()
        if manually { attempt.join(recording) }
        status = .checking
        defaults.set(now(), forKey: "updates.lastAttempt")
        // An interrupted or failed check at login should not cost a whole day.
        defaults.set(true, forKey: "updates.retry")
        if automatic { schedule(after: cadence.retryInterval) }
        let task = Task { [weak self, fetch, fallback] in
            // A cancelled transport may finish after a replacement has already started.
            defer {
                if let self, self.request?.attempt === attempt {
                    self.request = nil
                    if Task.isCancelled { self.status = .idle }
                }
            }
            guard !Task.isCancelled else { return }
            let latest: ReleaseVersion
            do {
                latest = try await fetch()
            } catch {
                guard !Task.isCancelled else { return }
                guard attempt.manual, let reason = CheckFailure.reason(for: error) else {
                    self?.status = .idle
                    return
                }

                // Keep the website failure and its retry schedule even if GitHub responds.
                var hint: ReleaseVersion?
                if let fallback, reason.allowsGitHubFallback {
                    self?.status = .checkingGitHub
                    do {
                        hint = try await fallback()
                    } catch {
                        // Cancellation ends the entire check. Other fallback errors
                        // leave the original website diagnosis intact.
                        guard !Task.isCancelled else { return }
                        if CheckFailure.reason(for: error) == nil {
                            self?.status = .idle
                            return
                        }
                    }
                }
                guard !Task.isCancelled, let self else { return }
                attempt.recording?.record { $0.lastManualUpdateFailure = reason }
                let previous = self.defaults.string(forKey: "updates.latest").flatMap(ReleaseVersion.init)
                if let hint, hint > installed, hint >= (previous ?? installed), hint != self.available {
                    self.status = .gitHubHint(reason, hint)
                } else {
                    self.status = .failed(reason)
                }
                return
            }
            guard !Task.isCancelled, let self else { return }
            let manual = attempt.manual
            self.defaults.removeObject(forKey: "updates.retry")
            if self.automatic { self.schedule(after: self.cadence.regularInterval) }
            self.defaults.set(latest.number, forKey: "updates.latest")
            let skipped = self.defaults.string(forKey: "updates.skipped") == latest.number
            self.available = latest > installed && (manual || !skipped) ? latest : nil
            self.status = latest <= installed ? .current : (self.available == nil ? .skipped : .idle)
        }
        request = (attempt, task)
        return task
    }
}

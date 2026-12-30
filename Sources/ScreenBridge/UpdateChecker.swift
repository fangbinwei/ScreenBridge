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

/// Pair a version with its own installation source. Only the version number
/// survives a relaunch. Never attach a different release's XML to a cached badge.
struct UpdateOffer: Equatable {
    enum Source: Equatable {
        case github(Data), website, cached
    }

    let version: ReleaseVersion
    let source: Source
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

    static func fetchWebsite() async throws -> ReleaseVersion {
        let session = makeSession(timeout: 15, wait: true)
        defer { session.invalidateAndCancel() }
        return try await read(from: session)
    }

    static func fetchGitHub() async throws -> UpdateOffer {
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

    /// Ignore release links and asset URLs. Sparkle must still verify the recovered XML.
    static func readGitHub(from session: URLSession) async throws -> UpdateOffer {
        struct Release: Decodable {
            let tag_name: String
            let draft, prerelease: Bool
            let body: String?
        }
        let data = try await readData(from: session, endpoint: github, accept: "application/vnd.github+json",
                                      byteLimit: 128 * 1024)
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease, release.tag_name.hasPrefix("v"),
              let version = ReleaseVersion(String(release.tag_name.dropFirst())) else {
            throw CheckFailure.invalidVersion
        }
        let source = release.body.flatMap(embeddedFeed).map(UpdateOffer.Source.github) ?? .website
        return UpdateOffer(version: version, source: source)
    }

    /// Same marker and size limit as scripts/sign-appcast.py. Only the exact
    /// bytes are passed to Sparkle. Release notes are never treated as a URL.
    static func embeddedFeed(_ notes: String) -> Data? {
        let prefix = "<!-- screenbridge-appcast-v1:"
        let suffix = " -->"
        let lines = notes.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let markers = lines.filter { $0.contains(prefix) }
        guard markers.count == 1, let line = markers.first,
              line.hasPrefix(prefix), line.hasSuffix(suffix) else { return nil }
        let encoded = String(line.dropFirst(prefix.count).dropLast(suffix.count))
        guard !encoded.isEmpty, encoded.utf8.count <= 4 * ((16384 + 2) / 3),
              let xml = Data(base64Encoded: encoded), xml.count <= 16384,
              xml.base64EncodedString() == encoded else { return nil }
        return xml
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
        case 403 where http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
                    || http.value(forHTTPHeaderField: "Retry-After") != nil:
            throw CheckFailure.rateLimit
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
        case idle, checking, checkingWebsite, current, failed(CheckFailure), skipped, installing, staged, installFailed, checkAgain
    }
    @Published private(set) var status: Status = .idle {
        didSet {
            if oldValue == .installing && status != .installing { onInstallerClosed?() }
        }
    }
    var onInstallerClosed: (() -> Void)?
    @Published private(set) var automatic: Bool
    // Publish the scope and the release together so observers never badge a manual alternative.
    private struct Notice {
        let offer: UpdateOffer
        var belowSkippedVersion = false
    }
    var available: ReleaseVersion? { notice?.offer.version }
    var showingManualAlternative: Bool { notice?.belowSkippedVersion == true }
    @Published private var notice: Notice? {
        didSet { onAvailabilityChange?() }
    }
    var onAvailabilityChange: (() -> Void)?
    /// Looking up a skipped release manually should not restore its menu badge.
    var showingSkippedVersion: Bool {
        guard let available else { return false }
        return available.number == defaults.string(forKey: "updates.skipped")
    }
    var menuUpdate: ReleaseVersion? {
        automatic && !showingSkippedVersion && !showingManualAlternative ? available : nil
    }

    private var hiddenSkippedVersion: ReleaseVersion? {
        guard notice == nil, let latest = defaults.string(forKey: "updates.latest"),
              latest == defaults.string(forKey: "updates.skipped") else { return nil }
        return ReleaseVersion(latest)
    }

    let installed: ReleaseVersion?
    let canCheck: Bool
    private let installer: UpdateInstalling?
    var supportsInstallation: Bool { canCheck && installer != nil }
    var holdsUpdateFiles: Bool { status == .installing || status == .staged }
    private var checking: Bool { status == .checking || status == .checkingWebsite }
    var busy: Bool { checking || holdsUpdateFiles }
    private let defaults: AppPreferences
    private let github: () async throws -> UpdateOffer
    private let website: (() async throws -> ReleaseVersion)?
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
                  installer: rehearsal ? nil : UpdateInstaller())
    }

    init(defaults: AppPreferences, version: String?,
         repository: String = UpdateFeed.repository, development: Bool = false,
         installer: UpdateInstalling? = nil,
         website: (() async throws -> ReleaseVersion)? = UpdateFeed.fetchWebsite,
         now: @escaping () -> Date = Date.init,
         github: @escaping () async throws -> UpdateOffer = UpdateFeed.fetchGitHub) {
        self.defaults = defaults
        self.installer = installer
        self.now = now
        self.github = github
        self.website = website
        installed = version.flatMap(ReleaseVersion.init)
        canCheck = !development && installed != nil && repository.lowercased() == UpdateFeed.repository.lowercased()
        automatic = canCheck && defaults.bool(forKey: "updates.automatic")
        if automatic { restoreNotice() }
    }

    private func restoreNotice() {
        if let installed, let value = defaults.string(forKey: "updates.latest"),
           let cached = ReleaseVersion(value), cached > installed,
           value != defaults.string(forKey: "updates.skipped") {
            if available != cached { notice = Notice(offer: UpdateOffer(version: cached, source: .cached)) }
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
        if showingManualAlternative { notice = nil }
        if checking { status = .idle }
    }

    func setAutomatic(_ enabled: Bool) {
        guard canCheck, !defaults.cleared, !holdsUpdateFiles, enabled != automatic else { return }
        automatic = enabled
        defaults.set(enabled, forKey: "updates.automatic")
        if enabled {
            if case .failed = status { status = .idle }
            restoreNotice()
            checkIfDue()
        } else {
            timer?.invalidate()
            timer = nil
            notice = nil
            if request?.attempt.manual != true {
                if request != nil { defaults.removeObject(forKey: "updates.lastAttempt") }
                request?.task.cancel()
                request = nil
                status = .idle
            }
        }
    }

    func skip() {
        guard let available, !busy else { return }
        // Sparkle can also return .skipped from its own dialog.
        if !showingManualAlternative { defaults.set(available.number, forKey: "updates.skipped") }
        notice = nil
        status = .skipped
    }

    /// Only a click in General can reach this path. Sparkle displays the final
    /// confirmation, verifies the archive, and coordinates termination and relaunch.
    func reviewUpdate() {
        if status == .installing { installer?.focus(); return }
        guard supportsInstallation, let installer, !defaults.cleared, !busy,
              let installed, let notice, notice.offer.version > installed else { return }
        status = .installing
        do {
            try installer.present(notice.offer) { [weak self, preserveLatest = notice.belowSkippedVersion] result in
                guard let self, !self.defaults.cleared else { return }
                switch result {
                case .skipped:
                    self.status = .idle
                    self.skip()
                case .dismissed: self.status = .idle
                case .staged: self.status = .staged
                case .failed: self.status = .installFailed
                case .releaseChanged:
                    // Don't keep offering the same stale badge or install another
                    // version without asking the user to review it first.
                    if !preserveLatest { self.defaults.removeObject(forKey: "updates.latest") }
                    self.notice = nil
                    self.status = .checkAgain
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

    private func fail(_ attempt: Attempt, github: CheckFailure, website: CheckFailure? = nil) {
        guard attempt.manual else { status = .idle; return }
        let cause = website ?? github
        attempt.recording?.record {
            $0.lastManualUpdateFailure = cause
            $0.lastManualGitHubFailure = github
            $0.lastManualWebsiteFailure = website
        }
        status = .failed(cause)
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
        // Each new request needs fresh agreement, even after a previous manual success.
        if showingManualAlternative { notice = nil }
        let hiddenAtStart = hiddenSkippedVersion
        let attempt = Attempt()
        if manually { attempt.join(recording) }
        status = .checking
        defaults.set(now(), forKey: "updates.lastAttempt")
        // An interrupted or failed check at login should not cost a whole day.
        defaults.set(true, forKey: "updates.retry")
        if automatic { schedule(after: cadence.retryInterval) }
        let task = Task { [weak self, github, website] in
            // A cancelled transport may finish after a replacement has already started.
            defer {
                if let self, self.request?.attempt === attempt {
                    self.request = nil
                    if Task.isCancelled { self.status = .idle }
                }
            }
            guard !Task.isCancelled else { return }
            let cached = self?.defaults.string(forKey: "updates.latest").flatMap(ReleaseVersion.init)
            let result: Notice
            var earlier: UpdateOffer?
            var primaryFailure: CheckFailure?
            do {
                let primary = try await github()
                if let cached, cached > installed, primary.version < cached {
                    // Only a parsed live release can corroborate an earlier website version.
                    if cached == hiddenAtStart, primary.version >= installed, primary.source != .cached {
                        earlier = primary
                    }
                    throw CheckFailure.invalidVersion
                }
                result = Notice(offer: primary)
            } catch {
                guard !Task.isCancelled else { return }
                guard let reason = CheckFailure.reason(for: error) else {
                    self?.status = .idle
                    return
                }
                primaryFailure = reason
                guard let website, reason.allowsFallback else {
                    self?.fail(attempt, github: reason)
                    return
                }
                self?.status = .checkingWebsite
                do {
                    let version = try await website()
                    guard !Task.isCancelled else { return }
                    // A Pages deployment can trail a published release. Never erase a
                    // newer known release or claim an older build is up to date.
                    if version >= max(installed, cached ?? installed) {
                        result = Notice(offer: UpdateOffer(version: version, source: .website))
                    } else if let earlier, version == earlier.version,
                              version == installed || attempt.manual,
                              self?.hiddenSkippedVersion == hiddenAtStart {
                        // Both sources can confirm the installed version on any check. Only a
                        // manual check (including a late join) may offer a newer one below the skip.
                        result = Notice(offer: earlier, belowSkippedVersion: true)
                        primaryFailure = nil
                    } else {
                        self?.fail(attempt, github: reason, website: .invalidVersion)
                        return
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    guard let secondary = CheckFailure.reason(for: error) else {
                        self?.status = .idle
                        return
                    }
                    self?.fail(attempt, github: reason, website: secondary)
                    return
                }
            }
            guard !Task.isCancelled, let self, self.request?.attempt === attempt,
                  !self.defaults.cleared else { return }
            attempt.recording?.record {
                $0.lastManualGitHubFailure = primaryFailure
                $0.lastManualWebsiteFailure = nil
            }
            let latest = result.offer.version
            let manual = attempt.manual
            self.defaults.removeObject(forKey: "updates.retry")
            if self.automatic { self.schedule(after: self.cadence.regularInterval) }
            if !result.belowSkippedVersion { self.defaults.set(latest.number, forKey: "updates.latest") }
            let skipped = self.defaults.string(forKey: "updates.skipped") == latest.number
            self.notice = latest > installed && (manual || !skipped) ? result : nil
            self.status = latest <= installed ? .current : (self.available == nil ? .skipped : .idle)
        }
        request = (attempt, task)
        return task
    }
}

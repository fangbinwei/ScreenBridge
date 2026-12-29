import Foundation

/// Only these categories may reach Settings and the opt-in diagnostic summary.
enum CheckFailure: String, Error, Encodable, CaseIterable {
    case offline, network, timeout, tls, authenticationRequired, proxyConnection, rateLimit, server, http
    case sourceRejected, tooLarge, invalid, invalidVersion, unavailable

    var messageKey: String { "updates.failure." + rawValue }

    var allowsGitHubFallback: Bool {
        switch self {
        case .offline, .authenticationRequired, .proxyConnection: return false
        default: return true
        }
    }

    static func reason(for error: Error) -> Self? {
        if let reason = error as? Self { return reason }
        if error is CancellationError { return nil }
        if error is DecodingError { return .invalid }
        guard let code = (error as? URLError)?.code else { return .unavailable }
        switch code {
        case .cancelled, .userCancelledAuthentication: return nil
        case .userAuthenticationRequired: return .authenticationRequired
        case .notConnectedToInternet: return .offline
        case .timedOut: return .timeout
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost: return .network
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .clientCertificateRejected, .clientCertificateRequired: return .tls
        case .dataLengthExceedsMaximum: return .tooLarge
        case .cannotParseResponse: return .invalid
        default: return .unavailable
        }
    }
}

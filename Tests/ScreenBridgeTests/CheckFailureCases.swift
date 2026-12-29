/// Synthetic inputs for two different transports. Keep this in the test target.
struct CheckFailureCase: Sendable {
    let reason: String
    let feedFixture: String
    let diagnostic: String?  // nil means successful transport with malformed content

    static let cases = [
        Self(reason: "network", feedFixture: "dns", diagnostic: "lookup host.invalid: no such host"),
        Self(reason: "timeout", feedFixture: "timeout", diagnostic: "TLS handshake timeout"),
        Self(reason: "proxyConnection", feedFixture: "proxy", diagnostic: "HTTP 407: connection refused"),
        Self(reason: "rateLimit", feedFixture: "rate", diagnostic: "HTTP 429"),
        Self(reason: "server", feedFixture: "maintenance", diagnostic: "HTTP 503"),
        Self(reason: "invalid", feedFixture: "html", diagnostic: nil),
        Self(reason: "unavailable", feedFixture: "unknown", diagnostic: "Unexpected failure #404")
    ]

    static let untrusted = "test-token-493 /synthetic/private https://host.invalid/?signature=hidden493"
}

import Foundation
import Network

/// Give Sparkle the original signed XML without writing it to disk. The only
/// resource served is this session's appcast. Sparkle fetches the ZIP itself.
@MainActor
final class UpdateFeedBridge {
    private enum State {
        case idle, starting(CheckedContinuation<URL, Error>), serving(String), stopped
    }

    private let feed: Data
    private let path = "/\(UUID().uuidString)/appcast.xml"
    private let listener: NWListener
    private var state = State.idle
    private var clients: [ObjectIdentifier: NWConnection] = [:]

    init(feed: Data) throws {
        guard (1...16_384).contains(feed.count) else { throw URLError(.badServerResponse) }
        self.feed = feed
        let tcp = NWParameters.tcp
        tcp.requiredInterfaceType = .loopback
        tcp.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: tcp)
        listener.newConnectionLimit = 16
    }

    deinit {
        listener.cancel()
        for client in clients.values { client.cancel() }
    }

    func start() async throws -> URL {
        guard case .idle = state else { throw URLError(.cannotConnectToHost) }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let url = try await withCheckedThrowingContinuation { continuation in
                state = .starting(continuation)
                listener.stateUpdateHandler = { [weak self] event in
                    MainActor.assumeIsolated { self?.handle(event) }
                }
                listener.newConnectionHandler = { [weak self] client in
                    MainActor.assumeIsolated {
                        guard let self else { client.cancel(); return }
                        self.accept(client)
                    }
                }
                listener.start(queue: .main)
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    if case .starting = self?.state { self?.finish(URLError(.timedOut)) }
                }
            }
            try Task.checkCancellation()
            return url
        } onCancel: {
            Task { @MainActor [weak self] in self?.stop() }
        }
    }

    private func handle(_ event: NWListener.State) {
        switch event {
        case .ready:
            guard case .starting(let pending) = state else { return }
            guard let port = listener.port else { finish(URLError(.cannotConnectToHost)); return }
            let authority = "127.0.0.1:\(port.rawValue)"
            guard let url = URL(string: "http://\(authority)\(path)") else { finish(URLError(.badURL)); return }
            state = .serving(authority)
            pending.resume(returning: url)
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.stop() }
        case .failed(let error): finish(error)
        default: break
        }
    }

    func stop() { finish(CancellationError()) }

    private func finish(_ error: Error) {
        if case .starting(let pending) = state { pending.resume(throwing: error) }
        state = .stopped
        listener.cancel()
        for client in clients.values { client.cancel() }
        clients.removeAll()
    }

    private func accept(_ client: NWConnection) {
        guard case .serving = state, clients.count < 4 else { client.cancel(); return }
        clients[ObjectIdentifier(client)] = client
        client.start(queue: .main)
        read(client, buffer: Data())
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak client] in
            if let client { self?.close(client) }
        }
    }

    private func close(_ client: NWConnection) {
        clients.removeValue(forKey: ObjectIdentifier(client))?.cancel()
    }

    private func read(_ client: NWConnection, buffer: Data) {
        let remaining = 8192 - buffer.count
        client.receive(minimumIncompleteLength: 1, maximumLength: remaining) { [weak self] bytes, _, eof, error in
            MainActor.assumeIsolated {
                guard let self, self.clients[ObjectIdentifier(client)] != nil else { return }
                guard error == nil, let bytes, !bytes.isEmpty else { self.close(client); return }
                let data = buffer + bytes
                if let end = data.range(of: Data("\r\n\r\n".utf8)) {
                    self.reply(to: client, header: String(decoding: data[..<end.lowerBound], as: UTF8.self))
                } else if eof || bytes.count >= remaining {
                    self.close(client)
                } else {
                    self.read(client, buffer: data)
                }
            }
        }
    }

    private func reply(to client: NWConnection, header: String) {
        guard case .serving(let authority) = state else { close(client); return }
        let lines = header.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
        // The updater may append query parameters. Never accept absolute URLs or another host.
        let valid = request.count == 3 && (request[0] == "GET" || request[0] == "HEAD")
            && request[1].prefix(while: { $0 != "?" }) == path && request[2] == "HTTP/1.1"
            && hosts.count == 1 && hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces) == authority
        let status = valid ? "200 OK" : "404 Not Found"
        var response = Data("HTTP/1.1 \(status)\r\nContent-Type: application/xml\r\nContent-Length: \(valid ? feed.count : 0)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
        if valid && request[0] == "GET" { response.append(feed) }
        client.send(content: response, completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated { self?.close(client) }
        })
    }
}

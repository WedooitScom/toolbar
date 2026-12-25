import Foundation
import Network

/// Serveur HTTP minimal, lié à 127.0.0.1 uniquement, qui reçoit la redirection OAuth.
final class LoopbackServer: Sendable {
    private static let maxRequestSize = 16 * 1024

    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.nicolasdeloyer.toolbar.loopback")
    private let expectedState: String
    private let results: AsyncStream<OAuthCallback>
    private let resultsContinuation: AsyncStream<OAuthCallback>.Continuation

    init(expectedState: String) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        self.expectedState = expectedState
        (results, resultsContinuation) = AsyncStream.makeStream()
    }

    /// Démarre l'écoute et renvoie le port éphémère attribué.
    func start() async throws -> UInt16 {
        let (states, continuation) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { continuation.yield($0) }
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
        for await state in states {
            switch state {
            case .ready:
                if let port = listener.port?.rawValue { return port }
            case .failed(let error), .waiting(let error):
                throw GoogleError.loopback(error.localizedDescription)
            default:
                continue
            }
        }
        throw CancellationError()
    }

    func waitForCode() async throws -> String {
        for await result in results {
            switch result {
            case .code(let code): return code
            case .failure(let error): throw error
            case .ignored: continue
            }
        }
        throw CancellationError()
    }

    func stop() {
        listener.cancel()
        resultsContinuation.finish()
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        // Une connexion muette ne doit pas rester ouverte indéfiniment.
        queue.asyncAfter(deadline: .now() + 10) { connection.cancel() }
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            let buffer = buffer + (data ?? Data())
            guard let self, error == nil, buffer.count <= Self.maxRequestSize else { return connection.cancel() }
            if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                respond(to: buffer, on: connection)
            } else if isComplete {
                connection.cancel()
            } else {
                receive(connection, buffer: buffer)
            }
        }
    }

    private func respond(to request: Data, on connection: NWConnection) {
        let requestLine = String(decoding: request, as: UTF8.self).prefix { $0 != "\r\n" }.split(separator: " ")
        let result = requestLine.count == 3 && requestLine[0] == "GET"
            ? OAuthCallback.parse(target: String(requestLine[1]), expectedState: expectedState)
            : .ignored

        let (status, text) = switch result {
        case .code: ("200 OK", String(localized: "Autorisation reçue. Vous pouvez fermer cet onglet et revenir à Toolbar."))
        case .failure: ("200 OK", String(localized: "Connexion refusée ou interrompue. Revenez à Toolbar pour réessayer."))
        case .ignored: ("404 Not Found", String(localized: "Page inconnue."))
        }
        let body = "<!doctype html><meta charset=utf-8><title>Toolbar</title><p style=\"font:16px system-ui;margin:3em\">\(text)"
        let response = """
            HTTP/1.1 \(status)\r
            Content-Type: text/html; charset=utf-8\r
            Content-Length: \(body.utf8.count)\r
            Cache-Control: no-store\r
            Referrer-Policy: no-referrer\r
            Connection: close\r
            \r
            \(body)
            """
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [resultsContinuation] _ in
            connection.cancel()
            // Après l'envoi, pour que le navigateur affiche la page avant l'arrêt du serveur.
            resultsContinuation.yield(result)
        })
    }
}

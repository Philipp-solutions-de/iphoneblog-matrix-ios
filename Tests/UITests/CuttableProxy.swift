import Foundation
import Network

/// The way from the app to the test homeserver, which a test can cut (ios#551): the simulator has
/// no flight mode, and the app has no switch for one. The app talks to this proxy in the test's
/// own process; the test itself keeps talking to the server directly.
final class CuttableProxy {
    /// What the app gets as its homeserver.
    private(set) var url = ""
    private let queue = DispatchQueue(label: "cuttable-proxy")
    private let listener: NWListener
    private let upstream: NWEndpoint
    private var open: [ObjectIdentifier: [NWConnection]] = [:]
    private var isCut = false
    private var refused: [String] = []
    private var refusedCount = 0
    private var refusedByPart: [String: Int] = [:]
    private var failing: [String] = []
    private var delayed: [(part: String, seconds: Double)] = []
    private var counted: [String: Int] = [:]

    struct Failed: Error { let why: String }

    init(to base: String) throws {
        guard let parts = URLComponents(string: base), parts.scheme == "http", let host = parts.host,
              let port = parts.port.flatMap({ NWEndpoint.Port(rawValue: UInt16($0)) }) else { throw Failed(why: "no http address with a port: \(base)") }
        upstream = .hostPort(host: NWEndpoint.Host(host), port: port)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 10) == .success, let port = listener.port, port.rawValue != 0 else { throw Failed(why: "the proxy did not start") }
        url = "http://127.0.0.1:\(port.rawValue)"
    }

    /// No network: every connection breaks, and no new one comes up.
    func cut() { queue.sync { isCut = true; closeAll() } }
    /// Requests whose text contains one of `parts` break; the others pass.
    func refuse(_ parts: String...) { refuse(parts) }
    func refuse(_ parts: [String]) { queue.sync { refused = parts } }
    /// Requests whose text contains one of `parts` get a server error (500); the others pass.
    func fail(_ parts: [String]) { queue.sync { failing = parts } }
    /// How many requests `refuse` has broken.
    var refusals: Int { queue.sync { refusedCount } }
    /// How many requests `refuse` has broken for one of its parts (ios#607).
    func refusals(of part: String) -> Int { queue.sync { refusedByPart[part, default: 0] } }
    /// Requests whose text contains `part` reach the server this much later (several parts add up
    /// to a list; the first that matches counts).
    func delay(_ part: String, by seconds: Double) { queue.sync { delayed.append((part, seconds)) } }
    /// Requests whose text contains `part` are counted from now on, from 0.
    func count(_ part: String) { queue.sync { counted[part] = 0 } }
    func counts(of part: String) -> Int { queue.sync { counted[part] ?? 0 } }
    /// The network is back.
    func restore() { queue.sync { isCut = false; refused = []; failing = []; delayed = [] } }
    func stop() { queue.sync { closeAll(); listener.cancel() } }

    private func closeAll() {
        open.values.joined().forEach { $0.cancel() }
        open = [:]
    }

    private func accept(_ app: NWConnection) {
        guard !isCut else { app.cancel(); return }
        let server = NWConnection(to: upstream, using: .tcp)
        let id = ObjectIdentifier(app)
        open[id] = [app, server]
        app.start(queue: queue)
        server.start(queue: queue)
        pass(from: app, to: server, id: id, isRequest: true)
        pass(from: server, to: app, id: id, isRequest: false)
    }

    private func pass(from: NWConnection, to: NWConnection, id: ObjectIdentifier, isRequest: Bool) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isDone, error in
            guard let self else { return }
            if isRequest, let data, let part = refused.first(where: { data.range(of: Data($0.utf8)) != nil }) {
                refusedCount += 1
                refusedByPart[part, default: 0] += 1
                close(id)
                return
            }
            if isRequest, let data, !counted.isEmpty {
                let text = String(decoding: data, as: UTF8.self)
                for part in counted.keys { counted[part, default: 0] += text.components(separatedBy: part).count - 1 }
            }
            if isRequest, let data, failing.contains(where: { data.range(of: Data($0.utf8)) != nil }) {
                let body = #"{"errcode":"M_UNKNOWN","error":"the test's proxy"}"#
                let answer = "HTTP/1.1 500 Internal Server Error\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                from.send(content: Data(answer.utf8), completion: .contentProcessed { [weak self] _ in self?.queue.async { self?.close(id) } })
                return
            }
            let goOn = { [weak self] in
                if let data, !data.isEmpty { to.send(content: data, completion: .contentProcessed { _ in }) }
                if isDone || error != nil { self?.close(id); return }
                self?.pass(from: from, to: to, id: id, isRequest: isRequest)
            }
            if isRequest, let data, let held = delayed.first(where: { data.range(of: Data($0.part.utf8)) != nil }) {
                queue.asyncAfter(deadline: .now() + held.seconds, execute: goOn)
            } else {
                goOn()
            }
        }
    }

    private func close(_ id: ObjectIdentifier) {
        open.removeValue(forKey: id)?.forEach { $0.cancel() }
    }
}

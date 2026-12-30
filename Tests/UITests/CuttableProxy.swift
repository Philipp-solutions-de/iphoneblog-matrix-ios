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
    private var refusedRequests: [String: Int] = [:]
    /// When each request was last refused: two at the same time take turns with their repeats.
    private var lastRefused: [Data: Date] = [:]
    private var failing: [String] = []
    private var delayed: [(part: String, seconds: Double)] = []
    private var answered: [(prefix: String, answer: (Request) -> Answer)] = []

    /// A request the test answers itself, and what it answers.
    struct Request { let method: String, path: String, body: [String: Any] }
    struct Answer { var status = 200, json: [String: Any] = [:] }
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
    /// How many of them the app itself sent. URLSession sends a request whose connection closes without
    /// an answer three times, the same bytes within a few hundredths of a second (measured: 26 ms at
    /// most), and tells the app of one failure (ios#626).
    func refusedRequests(of part: String) -> Int { queue.sync { refusedRequests[part, default: 0] } }
    /// Requests whose text contains `part` reach the server this much later (several parts add up
    /// to a list; the first that matches counts).
    func delay(_ part: String, by seconds: Double) { queue.sync { delayed.append((part, seconds)) } }
    /// What the app's own store of new messages asks (ChatNewsLoader), and nothing the counts ask:
    /// ReadPushCounts says `set_presence=offline` too, on another path.
    func delayTheStore(by seconds: Double) { delay("simplified_msc3575/sync?timeout=0&set_presence=offline", by: seconds) }
    /// Requests to a path that begins with `prefix` get this answer; the server never sees them.
    /// For an endpoint the test server does not have. `answer` runs off the proxy's queue, so it may
    /// ask the server itself. HTTP/1.1 without pipelining, as the app's URLSession talks.
    func answer(_ prefix: String, with answer: @escaping (Request) -> Answer) { queue.sync { answered.append((prefix, answer)) } }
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
                let isRepeat = lastRefused[data].map { Date().timeIntervalSince($0) < 0.3 } ?? false
                if !isRepeat { refusedRequests[part, default: 0] += 1 }
                lastRefused[data] = Date()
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
            if isRequest, let data, let answered = answered.first(where: { Self.isFor($0.prefix, data) }) {
                reply(to: data, on: from, id: id, with: answered.answer) { [weak self] in
                    self?.pass(from: from, to: to, id: id, isRequest: true)
                }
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

    private static func isFor(_ prefix: String, _ data: Data) -> Bool {
        let line = String(decoding: data.prefix(300), as: UTF8.self).split(separator: " ", maxSplits: 2)
        return line.count > 1 && line[1].hasPrefix(prefix)
    }

    /// Waits for the whole body, answers, and goes on with the connection's next request.
    private func reply(to data: Data, on app: NWConnection, id: ObjectIdentifier, with answer: @escaping (Request) -> Answer,
                       then next: @escaping () -> Void) {
        let end = data.range(of: Data("\r\n\r\n".utf8))
        let head = String(decoding: end.map { data[data.startIndex..<$0.lowerBound] } ?? data, as: UTF8.self).components(separatedBy: "\r\n")
        let length = head.first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
        guard let end, data.distance(from: end.upperBound, to: data.endIndex) >= length else {
            app.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] more, _, isDone, error in
                guard let self else { return }
                guard let more, !isDone, error == nil else { close(id); return }
                reply(to: data + more, on: app, id: id, with: answer, then: next)
            }
            return
        }
        let line = head[0].split(separator: " ")
        let body = (try? JSONSerialization.jsonObject(with: Data(data[end.upperBound...]))) as? [String: Any]
        let request = Request(method: String(line[0]), path: String(line[1]), body: body ?? [:])
        DispatchQueue.global().async { [queue] in
            let answer = answer(request)
            let json = (try? JSONSerialization.data(withJSONObject: answer.json)) ?? Data("{}".utf8)
            let head = "HTTP/1.1 \(answer.status) Test\r\nContent-Type: application/json\r\nContent-Length: \(json.count)\r\n\r\n"
            queue.async {
                app.send(content: Data(head.utf8) + json, completion: .contentProcessed { _ in })
                next()
            }
        }
    }

    private func close(_ id: ObjectIdentifier) {
        open.removeValue(forKey: id)?.forEach { $0.cancel() }
    }
}

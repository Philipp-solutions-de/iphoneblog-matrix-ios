import Network
import UIKit
import XCTest

/// A page on this Mac whose link preview a test brings about: it answers only once the test lets it, so the
/// preview is first a bar and then a title with a picture.
final class PreviewPage {
    /// What the page says of itself; nil: it has no title.
    private let title: String?
    private let colour: UIColor
    private let content: String
    private(set) var url = ""
    private let queue = DispatchQueue(label: "preview-page")
    private let listener: NWListener
    private var isOpen = false
    private var waiting: [() -> Void] = []
    private var asked = 0
    private let picture: Data

    init(title: String? = "Eine Seite", colour: UIColor = .systemTeal, content: String = "Text") throws {
        self.title = title
        self.content = content
        self.colour = colour
        picture = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).pngData { context in
            colour.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            // Apple's loader leaves out a picture of one colour only.
            UIColor.white.setFill()
            for x in stride(from: 0, to: 600, by: 100) { context.fill(CGRect(x: x, y: 0, width: 30, height: 400)) }
        }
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
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success, "the page's server did not start")
        url = "http://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)/seite"
    }

    /// Somebody has asked for the page: the preview waits.
    var isAskedFor: Bool { queue.sync { asked > 0 } }
    func answer() { queue.sync { isOpen = true; waiting.forEach { $0() }; waiting = [] } }
    func stop() { queue.sync { listener.cancel() } }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data else { return connection.cancel() }
            let path = String(decoding: data, as: UTF8.self).split(separator: " ").dropFirst().first?.split(separator: "?").first.map(String.init) ?? ""
            let reply = { [picture, url, title, content] in
                let base = url.replacingOccurrences(of: "/seite", with: "")
                let named = title.map { "<title>\($0)</title><meta property=\"og:title\" content=\"\($0)\">" } ?? ""
                let html = """
                <html><head>\(named)
                <meta property="og:image" content="\(base)/bild.png"></head><body>\(content)</body></html>
                """
                let (status, type, body) = path == "/seite" ? ("200 OK", "text/html; charset=utf-8", Data(html.utf8))
                    : path == "/bild.png" ? ("200 OK", "image/png", picture)
                    : ("404 Not Found", "text/plain", Data())
                let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            }
            if path == "/seite" { asked += 1 }
            if isOpen { reply() } else { waiting.append(reply) }
        }
    }
}

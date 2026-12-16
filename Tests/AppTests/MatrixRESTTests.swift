import XCTest
@testable import iphoneblog

/// The one helper for hand-built Matrix calls (ios#399): paths, the request, the answer and its
/// status. The calls against a real server are in IntegrationTests/MatrixRESTTests.
final class MatrixRESTTests: XCTestCase {
    func testAnIDIsOnePathSegment() {
        XCTAssertEqual(MatrixREST.segment("!abc-_~.D9:localhost"), "%21abc-_~.D9%3Alocalhost")
        XCTAssertEqual(MatrixREST.segment("$ev/+=?#x"), "%24ev%2F%2B%3D%3F%23x")
        XCTAssertEqual(MatrixREST.segment("@anna:iphoneblog.de"), "%40anna%3Aiphoneblog.de")
        XCTAssertEqual(MatrixREST.segment("Ä"), "%C3%84", "alphanumerics outside ASCII are encoded")
        XCTAssertEqual(MatrixREST.segment(""), "")
    }

    /// Whatever an ID holds, the server reads the same ID back out of the path.
    func testASegmentDecodesToTheID() throws {
        for id in ["!room:server", "$Ab+c/d=", "@x:y.z", "a b?c#d%e", "!NV-tYl6oQZpsaFBy-Q59k50QxoCvpxSYkVYbY56So8Q"] {
            let url = try XCTUnwrap(MatrixREST.url(homeserver: "https://h", path: "/rooms/\(MatrixREST.segment(id))/event"))
            XCTAssertEqual(url.pathComponents, ["/", "rooms", id, "event"], id)
        }
    }

    func testTheHomeserverLosesItsTrailingSlashes() {
        XCTAssertEqual(MatrixREST.url(homeserver: "https://h.example//", path: "/_matrix/x")?.absoluteString, "https://h.example/_matrix/x")
        XCTAssertEqual(MatrixREST.url(homeserver: "http://127.0.0.1:8008", path: "/_matrix/x")?.absoluteString, "http://127.0.0.1:8008/_matrix/x")
    }

    func testARequestCarriesTheTokenAndAJSONBody() throws {
        let get = try XCTUnwrap(MatrixREST.request(homeserver: "https://h/", path: "/_matrix/client/v3/account/whoami", token: "mat_t"))
        XCTAssertEqual(get.httpMethod, "GET")
        XCTAssertEqual(get.url?.absoluteString, "https://h/_matrix/client/v3/account/whoami")
        XCTAssertEqual(get.value(forHTTPHeaderField: "Authorization"), "Bearer mat_t")
        XCTAssertNil(get.value(forHTTPHeaderField: "Content-Type"))
        XCTAssertNil(get.httpBody)
        XCTAssertEqual(get.timeoutInterval, URLRequest(url: URL(string: "https://h")!).timeoutInterval)

        let body = Data(#"{"a":1}"#.utf8)
        let put = try XCTUnwrap(MatrixREST.request("PUT", homeserver: "https://h", path: "/p", token: "t", body: body, timeout: 6))
        XCTAssertEqual(put.httpMethod, "PUT")
        XCTAssertEqual(put.httpBody, body)
        XCTAssertEqual(put.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(put.timeoutInterval, 6)

        let upload = MatrixREST.request("POST", url: URL(string: "https://h/up")!, token: "t", contentType: "image/jpeg")
        XCTAssertEqual(upload.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
        XCTAssertNil(upload.httpBody)
    }

    func testAnAnswerSaysItsStatus() {
        XCTAssertTrue(MatrixREST.Answer(data: Data(), status: 200).ok)
        XCTAssertTrue(MatrixREST.Answer(data: Data(), status: 204).ok)
        XCTAssertFalse(MatrixREST.Answer(data: Data(), status: 404).ok)
        XCTAssertFalse(MatrixREST.Answer(data: Data(), status: 0).ok)

        let unknown = Data(#"{"errcode":"M_UNKNOWN_TOKEN","error":"Access token has expired","soft_logout":true}"#.utf8)
        XCTAssertTrue(MatrixREST.Answer(data: unknown, status: 401).unknownToken)
        XCTAssertFalse(MatrixREST.Answer(data: unknown, status: 403).unknownToken)
        XCTAssertFalse(MatrixREST.Answer(data: Data(#"{"errcode":"M_MISSING_TOKEN"}"#.utf8), status: 401).unknownToken)
    }

    /// A refused call throws a bad server response, as before, and the status goes with that
    /// error, not with the session (`lastAPIStatus` was shared between calls).
    func testARefusalCarriesItsOwnStatus() {
        let refused = MatrixREST.Answer(data: Data(), status: 429).failure
        XCTAssertEqual(refused.code, .badServerResponse)
        XCTAssertEqual(MatrixREST.status(of: refused), 429)
        XCTAssertTrue(ChatSession.countsAsOutage(refused.code, status: MatrixREST.status(of: refused) ?? 0) == false)
        XCTAssertTrue(ChatSession.countsAsOutage(MatrixREST.Answer(data: Data(), status: 502).failure.code, status: 502))
        XCTAssertNil(MatrixREST.status(of: URLError(.timedOut)))
        XCTAssertNil(MatrixREST.status(of: CocoaError(.fileNoSuchFile)))
    }

    func testSendReturnsEveryStatus() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RESTStub.self]
        let session = URLSession(configuration: configuration)
        defer { RESTStub.answers = [:] }
        RESTStub.answers = ["/ok": (200, Data("{}".utf8)), "/gone": (404, Data(#"{"errcode":"M_NOT_FOUND"}"#.utf8))]

        let ok = try await MatrixREST.send(MatrixREST.request(url: URL(string: "https://stub/ok")!, token: "t"), session: session)
        XCTAssertEqual(ok.status, 200)
        XCTAssertEqual(ok.data, Data("{}".utf8))
        XCTAssertEqual(RESTStub.lastAuthorization, "Bearer t")

        let gone = try await MatrixREST.send(MatrixREST.request(url: URL(string: "https://stub/gone")!, token: "t"), session: session)
        XCTAssertEqual(gone.status, 404, "a 4xx is an answer, not a throw")
        XCTAssertFalse(gone.ok)
    }
}

final class RESTStub: URLProtocol {
    nonisolated(unsafe) static var answers: [String: (Int, Data)] = [:]
    nonisolated(unsafe) static var lastAuthorization: String?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastAuthorization = request.value(forHTTPHeaderField: "Authorization")
        let (status, data) = Self.answers[request.url?.path ?? ""] ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

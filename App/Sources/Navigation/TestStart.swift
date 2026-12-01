import Foundation

#if DEBUG
/// A UI test's start link, `<app scheme>://iphoneblog-ui-test-start?tab=chat&room=…&thread=<room>|<root>`:
/// the same start place the launch environment's IPHONEBLOG_START_* give, for a test that
/// shares a running app instead of launching it again (docs/ui-tests.md). Debug builds only.
enum TestStart {
    /// The link's query as IPHONEBLOG_START_* entries; nil for any other link.
    static func environment(_ url: URL) -> [String: String]? {
        guard url.host() == "iphoneblog-ui-test-start",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        var env: [String: String] = [:]
        for item in items {
            guard let value = item.value else { continue }
            env["IPHONEBLOG_START_" + item.name.uppercased()] = value
        }
        return env
    }
}
#endif

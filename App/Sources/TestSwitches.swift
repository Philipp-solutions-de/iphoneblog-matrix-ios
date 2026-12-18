import Foundation

/// The one place the app reads its test switches: the environment and launch arguments that UI,
/// integration, performance and screenshot runs hand to the app (docs/ui-tests.md). Every switch
/// keeps its name and its `#if DEBUG` at the place that uses it, so a Release build carries
/// neither the code nor the name (scripts/debug-only-markers.txt); this type holds no names.
///
/// Not here: MatrixClientFactory (IPHONEBLOG_HOMESERVER), which the share and notification
/// extensions compile as well, and ChatKit (Vendor/ElementX), a framework of its own.
enum TestSwitches {
    /// The whole environment, for code that reads several switches or takes them as a parameter.
    static var environment: [String: String] { ProcessInfo.processInfo.environment }

    /// The switch's value, nil when the run did not set it.
    static func value(_ name: String) -> String? { environment[name] }

    /// True when the run set the switch to "1".
    static func isOn(_ name: String) -> Bool { value(name) == "1" }

    /// True when the run passed this launch argument.
    static func hasArgument(_ argument: String) -> Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// Unit and integration tests run inside the app; they must not ask for push permission.
    static var isRunningTests: Bool { value("XCTestConfigurationFilePath") != nil }

    /// A simulator, or a UI or performance test pointing the app at a test server or fixture:
    /// it reports nothing home.
    static var isRunningPerfTests: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return value("IPHONEBLOG_PERF_STATS") != nil || value("IPHONEBLOG_HOMESERVER") != nil
            || value("IPHONEBLOG_BLOG_WEB") != nil
        #endif
    }
}

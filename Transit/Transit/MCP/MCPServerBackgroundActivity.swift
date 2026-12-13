#if os(macOS)
import Foundation

/// Keeps the process out of App Nap while the MCP listener serves requests.
///
/// Transit is usually idle and not frontmost when agents call it. macOS then
/// naps the app and runs every thread, including the MainActor and the NIO
/// event loops, in the background-throttled band. On a busy machine bounded
/// reads miss their deadline there (T-2455). Holding an activity for the
/// listener's lifetime opts out of App Nap; it still allows idle system sleep.
@MainActor
struct MCPServerBackgroundActivity {
    var begin: () -> NSObjectProtocol
    var end: (NSObjectProtocol) -> Void

    static let system = MCPServerBackgroundActivity(
        begin: {
            ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Serving MCP requests"
            )
        },
        end: { ProcessInfo.processInfo.endActivity($0) }
    )
}
#endif

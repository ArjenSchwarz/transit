#if os(macOS)
import Foundation
import Testing
@testable import Transit

/// Regression tests for T-2455: the MCP listener must hold a background
/// activity for as long as it serves requests.
///
/// Without one, macOS App Naps the idle, non-frontmost app and runs all of its
/// threads in the background-throttled band. Bounded reads then miss their
/// five-second deadline on a busy machine and every call returns READ_TIMEOUT.
///
/// Expected: exactly one activity while a listener is active, none otherwise.
/// Actual before the fix: the server never begins an activity.
extension MCPServerLifecycleTests {

    @MainActor
    final class ActivityRecorder {
        private(set) var began = 0
        private(set) var active: [NSObject] = []

        var activity: MCPServerBackgroundActivity {
            MCPServerBackgroundActivity(
                begin: {
                    let token = NSObject()
                    self.began += 1
                    self.active.append(token)
                    return token
                },
                end: { token in self.active.removeAll { $0 === token } }
            )
        }
    }

    @Test func listenerHoldsBackgroundActivityUntilStopped() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let recorder = ActivityRecorder()
        let server = MCPServer(toolHandler: env.handler, backgroundActivity: recorder.activity)
        let port = try availableLoopbackPort()

        await server.start(port: port)
        try #require(await waitUntilListening(port: port))
        #expect(recorder.active.count == 1, "A running listener must keep the app out of App Nap")

        await server.start(port: port)
        #expect(recorder.began == 1, "A repeated start for the active port must not begin a second activity")

        await server.stop()
        #expect(recorder.active.isEmpty, "Stopping the listener must release the activity")
    }

    @Test func restartHoldsExactlyOneBackgroundActivity() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let recorder = ActivityRecorder()
        let server = MCPServer(toolHandler: env.handler, backgroundActivity: recorder.activity)
        let port = try availableLoopbackPort()

        await server.start(port: port)
        try #require(await waitUntilListening(port: port))
        await server.restart(port: port)
        try #require(await waitUntilListening(port: port))
        #expect(recorder.active.count == 1, "A restart must not leak or drop the activity")
        #expect(recorder.began == 2, "A restart must end the old activity and begin a new one")

        await server.stop()
        #expect(recorder.active.isEmpty)
    }

    @Test func failedBindReleasesBackgroundActivity() async throws {
        let port = try availableLoopbackPort()
        let owner = MCPServer(toolHandler: try MCPTestHelpers.makeEnv().handler)
        await owner.start(port: port)
        try #require(await waitUntilListening(port: port))

        let recorder = ActivityRecorder()
        let server = MCPServer(toolHandler: try MCPTestHelpers.makeEnv().handler,
                               backgroundActivity: recorder.activity)
        await server.start(port: port)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while server.startError == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        try #require(server.startError != nil, "Second listener should fail to bind an occupied port")
        #expect(recorder.began == 1, "The activity covers the bind attempt")
        #expect(recorder.active.isEmpty, "A listener that failed to start must not keep the app awake")

        await server.stop()
        await owner.stop()
    }

    @Test func invalidPortTakesNoBackgroundActivity() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let recorder = ActivityRecorder()
        let server = MCPServer(toolHandler: env.handler, backgroundActivity: recorder.activity)

        await server.start(port: 70000)

        #expect(recorder.began == 0)
        await server.stop()
    }
}
#endif

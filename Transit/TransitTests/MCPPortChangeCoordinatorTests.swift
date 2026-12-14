#if os(macOS)
import Darwin
import Foundation
import Testing
@testable import Transit

@MainActor @Suite(.serialized)
struct MCPPortChangeCoordinatorTests {

    @Test func committedPortQueuesOnlyTheLatestDistinctEnabledValue() {
        var state = MCPPortChangeState()

        let queuedFirst = state.enqueueCommittedPort(3142, isEnabled: true)
        let queuedDuplicate = state.enqueueCommittedPort(3142, isEnabled: true)
        let queuedLatest = state.enqueueCommittedPort(3143, isEnabled: true)

        #expect(queuedFirst)
        #expect(!queuedDuplicate)
        #expect(queuedLatest)
        #expect(state.takePendingPort() == 3143)
        #expect(state.takePendingPort() == nil)
    }

    @Test func disabledServerDoesNotQueuePortChangeOrStartLater() {
        var state = MCPPortChangeState()

        let queuedWhileDisabled = state.enqueueCommittedPort(3142, isEnabled: false)
        #expect(!queuedWhileDisabled)
        #expect(state.takePendingPort() == nil)

        let queuedWhileEnabled = state.enqueueCommittedPort(3142, isEnabled: true)
        #expect(queuedWhileEnabled)
        state.cancelPendingPort()
        #expect(state.takePendingPort() == nil)
    }

    @Test func retryIsOfferedOnlyWhileEnabledWithAStartError() {
        let port = 3150
        #expect(MCPPortChangeState.showsRetry(isEnabled: true, startError: "Could not start", configuredPort: port))
        #expect(!MCPPortChangeState.showsRetry(isEnabled: true, startError: nil, configuredPort: port))
        #expect(!MCPPortChangeState.showsRetry(isEnabled: false, startError: "Could not start", configuredPort: port))
        #expect(!MCPPortChangeState.showsRetry(isEnabled: false, startError: nil, configuredPort: port))
    }

    /// Retrying an invalid port can only fail again, so the button is hidden
    /// until the configured port is one the server could bind.
    @Test func retryIsHiddenWhileConfiguredPortIsInvalid() {
        for port in [0, -1, 65536, 70000] {
            #expect(
                !MCPPortChangeState.showsRetry(isEnabled: true, startError: "Port is invalid", configuredPort: port),
                "Retry offered for invalid port \(port)"
            )
        }
    }

    @Test func retryIsOfferedForAnyValidConfiguredPort() {
        for port in [1, 3150, 65535] {
            #expect(
                MCPPortChangeState.showsRetry(isEnabled: true, startError: "Could not start", configuredPort: port),
                "Retry hidden for valid port \(port)"
            )
        }
    }

    @Test func retryResubmitsPortAfterFailedCommitButSuccessfulDuplicatesStaySuppressed() async {
        let coordinator = MCPPortChangeCoordinator(debounce: .seconds(60))
        var applied: [Int] = []
        let apply: MCPPortChangeCoordinator.PortChangeApplier = { applied.append($0) }

        coordinator.enqueueCommittedPort(3150, isEnabled: true, apply: apply)
        await coordinator.flushPendingPortChange()
        // The bind failure is invisible to the coordinator; re-committing is swallowed.
        coordinator.enqueueCommittedPort(3150, isEnabled: true, apply: apply)
        await coordinator.flushPendingPortChange()
        #expect(applied == [3150])

        await coordinator.retryCommittedPort(3150, apply: apply)
        #expect(applied == [3150, 3150])

        // After a retry the value is again the latest commit: duplicates stay suppressed.
        coordinator.enqueueCommittedPort(3150, isEnabled: true, apply: apply)
        await coordinator.flushPendingPortChange()
        #expect(applied == [3150, 3150])
    }

    @Test func setupCommandUsesActiveListenerPortUntilReplacementIsLive() {
        #expect(
            MCPPortChangeState.setupCommandPort(
                isEnabled: true,
                activeListenerPort: 3141
            ) == 3141
        )
        #expect(
            MCPPortChangeState.setupCommandPort(
                isEnabled: true,
                activeListenerPort: nil
            ) == nil
        )
        #expect(
            MCPPortChangeState.setupCommandPort(
                isEnabled: false,
                activeListenerPort: 3141
            ) == nil
        )
    }
}

@MainActor @Suite(.serialized)
struct MCPPortChangeLiveTests {

    /// Server level: a failed bind on the configured port recovers with the
    /// same `start(port:)` call once the port is free. This already worked.
    @Test func startOnSamePortSucceedsAfterOccupantReleasesIt() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let server = MCPServer(toolHandler: env.handler)
        let port = try MCPPortChangeLoopbackTestSupport.availablePort()
        let blocker = try MCPPortChangeLoopbackTestSupport.occupy(port: port)
        var blockerOpen = true
        defer { if blockerOpen { close(blocker) } }

        await server.start(port: port)
        try #require(
            await MCPPortChangeLoopbackTestSupport.waitUntil { server.startError != nil },
            "Bind failure was not reported"
        )
        #expect(!server.isListening)

        close(blocker)
        blockerOpen = false
        await server.start(port: port)
        #expect(
            await MCPPortChangeLoopbackTestSupport.waitUntil { server.isListening },
            "Retry on the same port did not start the listener: \(server.startError ?? "no error")"
        )
        #expect(server.startError == nil)
        await server.stop()
    }

    @Test func retryThroughCoordinatorStartsListenerOnFreedPort() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let server = MCPServer(toolHandler: env.handler)
        let coordinator = MCPPortChangeCoordinator(debounce: .seconds(60))
        let port = try MCPPortChangeLoopbackTestSupport.availablePort()
        let blocker = try MCPPortChangeLoopbackTestSupport.occupy(port: port)
        var blockerOpen = true
        defer { if blockerOpen { close(blocker) } }
        let apply: MCPPortChangeCoordinator.PortChangeApplier = { await server.start(port: $0) }

        coordinator.enqueueCommittedPort(port, isEnabled: true, apply: apply)
        await coordinator.flushPendingPortChange()
        try #require(
            await MCPPortChangeLoopbackTestSupport.waitUntil { server.startError != nil },
            "Bind failure was not reported"
        )
        #expect(MCPPortChangeState.showsRetry(isEnabled: true, startError: server.startError, configuredPort: port))

        close(blocker)
        blockerOpen = false
        await coordinator.retryCommittedPort(port, apply: apply)
        #expect(
            await MCPPortChangeLoopbackTestSupport.waitUntil { server.isListening },
            "Retry did not start the listener: \(server.startError ?? "no error")"
        )
        #expect(server.activePort == port)
        #expect(!MCPPortChangeState.showsRetry(isEnabled: true, startError: server.startError, configuredPort: port))
        await server.stop()
    }

    /// The server rejects an invalid port without binding; that error must
    /// not offer Retry, because the same value would be rejected again.
    @Test func invalidPortErrorDoesNotOfferRetry() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let server = MCPServer(toolHandler: env.handler)
        let invalidPort = MCPSettings.validPortRange.upperBound + 1

        await server.start(port: invalidPort)
        #expect(server.startError != nil)
        #expect(!server.isListening)
        #expect(
            !MCPPortChangeState.showsRetry(
                isEnabled: true, startError: server.startError, configuredPort: invalidPort
            )
        )
        await server.stop()
    }

    @Test func focusLossPortCommitReplacesLiveListenerWithoutSubmit() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let server = MCPServer(toolHandler: env.handler)
        let oldPort = try MCPPortChangeLoopbackTestSupport.availablePort()
        var committedPort = try MCPPortChangeLoopbackTestSupport.availablePort()
        while committedPort == oldPort {
            committedPort = try MCPPortChangeLoopbackTestSupport.availablePort()
        }
        let coordinator = MCPPortChangeCoordinator(debounce: .seconds(60))

        await server.start(port: oldPort)
        try #require(
            await MCPPortChangeLoopbackTestSupport.waitUntilListening(port: oldPort),
            "Initial listener did not start"
        )

        // This models a numeric TextField committing when it loses focus. No
        // onSubmit/Return event is sent.
        coordinator.enqueueCommittedPort(
            committedPort,
            isEnabled: true
        ) { port in
            await server.start(port: port)
        }
        await coordinator.flushPendingPortChange()

        #expect(
            await MCPPortChangeLoopbackTestSupport.waitUntilListening(port: committedPort),
            "Focus-loss port commit did not replace the listener: \(server.startError ?? "no error")"
        )
        #expect(server.activePort == committedPort)
        #expect(
            !MCPPortChangeLoopbackTestSupport.canConnect(to: oldPort),
            "Old listener remained bound after focus-loss commit"
        )
        await server.stop()
    }
}

private enum MCPPortChangeLoopbackTestSupport {

    static func waitUntilListening(port: Int, timeout: Duration = .seconds(3)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if canConnect(to: port) {
                return true
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    @MainActor static func waitUntil(
        timeout: Duration = .seconds(3),
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// Holds `port` with a listening socket so a server bind must fail.
    static func occupy(port: Int) throws -> Int32 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw MCPPortChangeLoopbackTestError.socketCreationFailed(errno) }
        var address = loopbackAddress(port: port)
        guard withSocketAddress(&address, { bind(descriptor, $0, $1) }) == 0,
              listen(descriptor, 1) == 0 else {
            let code = errno
            close(descriptor)
            throw MCPPortChangeLoopbackTestError.bindFailed(code)
        }
        return descriptor
    }

    static func canConnect(to port: Int) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }

        var address = loopbackAddress(port: port)
        return withSocketAddress(&address) { connect(descriptor, $0, $1) } == 0
    }

    static func availablePort() throws -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw MCPPortChangeLoopbackTestError.socketCreationFailed(errno) }
        defer { close(descriptor) }

        var address = loopbackAddress(port: 0)
        guard withSocketAddress(&address, { bind(descriptor, $0, $1) }) == 0 else {
            throw MCPPortChangeLoopbackTestError.bindFailed(errno)
        }

        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        guard result == 0 else { throw MCPPortChangeLoopbackTestError.socketNameFailed(errno) }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    private static func loopbackAddress(port: Int) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return address
    }

    private static func withSocketAddress<T>(
        _ address: inout sockaddr_in,
        _ body: (UnsafePointer<sockaddr>, socklen_t) -> T
    ) -> T {
        withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }
}

private enum MCPPortChangeLoopbackTestError: Error {
    case socketCreationFailed(Int32)
    case bindFailed(Int32)
    case socketNameFailed(Int32)
}
#endif

#if os(macOS)
import Darwin
import Foundation
import Testing
@testable import Transit

/// Regression tests for T-2006 (and T-1767): the sync heartbeat must run only
/// while the MCP listener is actually bound. A failed start or restart used to
/// leave it writing every 60 seconds because the call sites started it
/// independently of the server's real state.
///
/// Not covered: the SwiftUI Settings toggle and `TransitApp.startMCPServerIfEnabled`
/// themselves. They no longer touch the heartbeat; the only wiring is
/// `SyncManager.followMCPServer`, which `TransitApp.init` calls and these tests exercise.
@MainActor @Suite(.serialized)
struct MCPHeartbeatLifecycleTests {
    private struct Rig {
        let server: MCPServer
        let sync: SyncManager
        let store: TestModelContainer
        let env: MCPTestEnv
    }

    /// A private gate by default, so no test touches `DatabaseMaintenanceGate.shared`.
    private func makeRig(maintenance: DatabaseMaintenanceGate = DatabaseMaintenanceGate()) throws -> Rig {
        let env = try MCPTestHelpers.makeEnv()
        let store = try TestModelContainer()
        let sync = SyncManager()
        sync.recordActiveCloudSync(true)
        let server = MCPServer(toolHandler: env.handler)
        sync.followMCPServer(server, container: store.container, maintenance: maintenance)
        return Rig(server: server, sync: sync, store: store, env: env)
    }

    @Test func invalidPortLeavesHeartbeatStopped() async throws {
        let rig = try makeRig()
        await rig.server.start(port: 70000)
        #expect(rig.server.startError != nil)
        #expect(!rig.sync.isHeartbeatRunning)
        await rig.server.stop()
    }

    @Test func bindFailureOnOccupiedPortLeavesHeartbeatStopped() async throws {
        let rig = try makeRig()
        let port = try freePort()
        let blocker = try occupy(port)
        defer { close(blocker) }

        await rig.server.start(port: port)
        try #require(await waitUntil { rig.server.startError != nil }, "Bind failure was not reported")

        #expect(!rig.sync.isHeartbeatRunning)
        await rig.server.stop()
    }

    @Test func successfulStartRunsHeartbeatAndStopStopsIt() async throws {
        let rig = try makeRig()
        defer { rig.sync.stopHeartbeat() }
        let port = try freePort()

        await rig.server.start(port: port)
        try #require(await waitUntil { rig.sync.isHeartbeatRunning }, "Heartbeat did not start once bound")

        await rig.server.stop()
        #expect(!rig.sync.isHeartbeatRunning)
    }

    @Test func failedRestartOnOccupiedPortStopsRunningHeartbeat() async throws {
        let rig = try makeRig()
        defer { rig.sync.stopHeartbeat() }
        let port = try freePort()
        let busyPort = try freePort()
        let blocker = try occupy(busyPort)
        defer { close(blocker) }

        await rig.server.start(port: port)
        try #require(await waitUntil { rig.sync.isHeartbeatRunning })

        // Port change in Settings restarts only the server.
        await rig.server.start(port: busyPort)
        try #require(await waitUntil { rig.server.startError != nil })

        #expect(!rig.sync.isHeartbeatRunning)
        await rig.server.stop()
    }

    @Test func invalidPortRestartStopsRunningHeartbeat() async throws {
        let rig = try makeRig()
        defer { rig.sync.stopHeartbeat() }
        try await rig.server.start(port: freePort())
        try #require(await waitUntil { rig.sync.isHeartbeatRunning })

        await rig.server.start(port: 70000)

        #expect(!rig.sync.isHeartbeatRunning)
        await rig.server.stop()
    }

    @Test func successfulPortChangeKeepsHeartbeatRunning() async throws {
        let rig = try makeRig()
        defer { rig.sync.stopHeartbeat() }
        try await rig.server.start(port: freePort())
        try #require(await waitUntil { rig.sync.isHeartbeatRunning })

        try await rig.server.start(port: freePort())
        #expect(await waitUntil { rig.server.isListening && rig.sync.isHeartbeatRunning })
        await rig.server.stop()
    }

    /// Database replacement stops the heartbeat directly while the listener
    /// shuts down asynchronously. A listener that binds after that point (a
    /// pending port change) must not restart it against the replaced store.
    @Test func listenerBoundAfterDatabaseReplacementLeavesHeartbeatStopped() async throws {
        let gate = DatabaseMaintenanceGate()
        let rig = try makeRig(maintenance: gate)
        defer { rig.sync.stopHeartbeat() }
        let sync = rig.sync
        gate.install(container: rig.store.container, prepare: { [] }, finish: { sync.stopHeartbeat() })
        try await rig.server.start(port: freePort())
        try #require(await waitUntil { rig.sync.isHeartbeatRunning })

        try gate.didReplace(rig.store.container, availability: PersistenceAvailability())
        #expect(!rig.sync.isHeartbeatRunning)

        try await rig.server.start(port: freePort())
        try #require(await waitUntil { rig.server.isListening }, "Replacement listener did not bind")
        #expect(!rig.sync.isHeartbeatRunning)
        await rig.server.stop()
    }

    // MARK: - Helpers

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func address(_ port: Int) -> sockaddr_in {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return addr
    }

    private func bindSocket(_ port: Int) throws -> Int32 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw HeartbeatTestError.socket(errno) }
        var addr = address(port)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            close(descriptor)
            throw HeartbeatTestError.socket(code)
        }
        return descriptor
    }

    /// An unused port: bind port 0, read it back, release it.
    private func freePort() throws -> Int {
        let descriptor = try bindSocket(0)
        defer { close(descriptor) }
        var addr = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard result == 0 else { throw HeartbeatTestError.socket(errno) }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    /// Holds `port` with a listening socket so the server's bind must fail.
    private func occupy(_ port: Int) throws -> Int32 {
        let descriptor = try bindSocket(port)
        guard listen(descriptor, 1) == 0 else {
            let code = errno
            close(descriptor)
            throw HeartbeatTestError.socket(code)
        }
        return descriptor
    }
}

private enum HeartbeatTestError: Error {
    case socket(Int32)
}
#endif

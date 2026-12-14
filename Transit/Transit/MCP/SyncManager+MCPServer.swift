#if os(macOS)
import SwiftData

extension SyncManager {
    /// Makes the heartbeat follow the MCP listener: it starts once the listener
    /// has bound and stops when the listener fails, exits or is stopped. This is
    /// the only place the heartbeat is tied to the server, so a failed start or
    /// restart (invalid port, port in use) can never leave it running.
    ///
    /// Database replacement stops the heartbeat until relaunch, so a listener
    /// that binds afterwards (a bind or port change already in flight) must not
    /// bring it back.
    func followMCPServer(_ server: MCPServer, container: ModelContainer,
                         maintenance: DatabaseMaintenanceGate = .shared) {
        server.onListeningChange = { [weak self] listening in
            let writesAllowed = (try? maintenance.requireMutationAvailable(in: container)) != nil
            if listening, writesAllowed {
                self?.startHeartbeat(container: container)
            } else {
                self?.stopHeartbeat()
            }
        }
    }
}
#endif

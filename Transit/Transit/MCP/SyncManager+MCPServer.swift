#if os(macOS)
import SwiftData

extension SyncManager {
    /// Makes the heartbeat follow the MCP listener: it starts once the listener
    /// has bound and stops when the listener fails, exits or is stopped. This is
    /// the only place the heartbeat is tied to the server, so a failed start or
    /// restart (invalid port, port in use) can never leave it running.
    func followMCPServer(_ server: MCPServer, container: ModelContainer) {
        server.onListeningChange = { [weak self] listening in
            if listening {
                self?.startHeartbeat(container: container)
            } else {
                self?.stopHeartbeat()
            }
        }
    }
}
#endif

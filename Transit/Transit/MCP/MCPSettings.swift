#if os(macOS)
import Foundation
import NIOCore
import NIOConcurrencyHelpers

@Observable
final class MCPSettings {

    private static let enabledKey = "mcpServerEnabled"
    private static let portKey = "mcpServerPort"
    private static let maintenanceToolsKey = "mcpMaintenanceToolsEnabled"
    @ObservationIgnored nonisolated private let maintenanceAvailability = NIOLockedValueBox(false)
    private let toolListChangeBroadcaster = MCPToolListChangeBroadcaster()

    @MainActor var subscriptionBroadcaster: MCPToolListChangeBroadcaster {
        toolListChangeBroadcaster
    }
    static var defaultPort: Int {
        let mode: AppPersistencePolicy.Mode = AppPersistencePolicy.isDevelopmentBuild ? .development : .production
        return mode.defaultMCPPort
    }
    private let defaults: UserDefaults

    /// Valid TCP port range. Port 0 means "any available port" to the OS and is
    /// not a usable fixed address for the MCP server, so it is excluded.
    ///
    /// `nonisolated` so it is also usable from the server's NIO threads — the
    /// class is `@MainActor` by default under this project's isolation setting,
    /// but a constant range is trivially `Sendable`.
    nonisolated static let validPortRange = 1...65535

    /// Whether a value is a usable TCP port for binding the MCP server.
    /// `nonisolated` so nonisolated callers such as `MCPPortChangeState` can
    /// use it; it only reads the constant range.
    nonisolated static func isValidPort(_ value: Int) -> Bool {
        validPortRange.contains(value)
    }

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }

    var port: Int {
        didSet { defaults.set(port, forKey: Self.portKey) }
    }

    /// Availability reads never hop to MainActor or inspect preferences.
    nonisolated var maintenanceToolsEnabledSnapshot: Bool {
        maintenanceAvailability.withLockedValue { $0 }
    }

    var maintenanceToolsEnabled: Bool {
        didSet {
            let enabled = maintenanceToolsEnabled
            maintenanceAvailability.withLockedValue { $0 = enabled }
            defaults.set(maintenanceToolsEnabled, forKey: Self.maintenanceToolsKey)
            guard maintenanceToolsEnabled != oldValue else { return }
            toolListChangeBroadcaster.notifyToolsListChanged()
        }
    }

    func finishToolListChangeSessions() {
        toolListChangeBroadcaster.finishAllSessions()
    }

    var activeToolListChangeStreamCount: Int {
        toolListChangeBroadcaster.activeStreamCount
    }

    init(mode: AppPersistencePolicy.Mode? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        let stored = defaults.integer(forKey: Self.portKey)
        self.port = Self.isValidPort(stored) ? stored : (mode?.defaultMCPPort ?? Self.defaultPort)
        let maintenanceEnabled = defaults.bool(forKey: Self.maintenanceToolsKey)
        self.maintenanceToolsEnabled = maintenanceEnabled
        maintenanceAvailability.withLockedValue { $0 = maintenanceEnabled }
    }
}

#endif

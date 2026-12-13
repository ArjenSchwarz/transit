import Foundation
import SwiftData

/// Store reads used by duplicate display ID cleanup: resolving a scanned record
/// back to its live object and probing the committed `permanentDisplayId`.
///
/// Extracted from `DisplayIDMaintenanceService` to keep that type focused on the
/// scan/reassign flow. The used-display-ID snapshots that used to live here moved
/// to `UsedDisplayIDs`, which is shared with the other allocation call sites and
/// throws rather than swallowing a fetch failure (T-1621).
struct DisplayIDRecordLookup {

    private let modelContext: ModelContext
    private let liveFetcher: any ModelFetching
    private let probeFetcher: (any ModelFetching)?

    /// `liveFetcher` reads registered objects; `probeFetcher` replaces the transient
    /// committed-state context. Both default to the real store and exist so tests can
    /// inject read failures.
    init(
        modelContext: ModelContext,
        liveFetcher: (any ModelFetching)? = nil,
        probeFetcher: (any ModelFetching)? = nil
    ) {
        self.modelContext = modelContext
        self.liveFetcher = liveFetcher ?? modelContext
        self.probeFetcher = probeFetcher
    }

    /// Deliberately a new transient context per read: a cached context would serve
    /// its own snapshot instead of the committed store value. Do not cache.
    private var probe: any ModelFetching {
        probeFetcher ?? ModelContext(modelContext.container)
    }

    // MARK: - Record resolution

    /// Fetch failures are thrown; a missing record returns nil (T-1769).
    func task(id: UUID) throws -> TransitTask? {
        let descriptor = FetchDescriptor<TransitTask>(predicate: #Predicate { $0.id == id })
        return try liveFetcher.fetch(descriptor).first
    }

    func milestone(id: UUID) throws -> Milestone? {
        let descriptor = FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == id })
        return try liveFetcher.fetch(descriptor).first
    }

    // MARK: - Promotion precondition probes

    /// Returns true only when the task exists and its committed display ID is still
    /// provisional. Fetch failures are thrown and a missing record returns false, so
    /// promotion fails closed instead of treating unreadable state as `nil` (T-2020).
    func taskIsStillProvisional(id: UUID) throws -> Bool {
        let descriptor = FetchDescriptor<TransitTask>(predicate: #Predicate { $0.id == id })
        let probe = ModelContext(modelContext.container)
        guard let task = try probe.fetch(descriptor).first else { return false }
        return task.permanentDisplayId == nil
    }

    /// Milestone companion to `taskIsStillProvisional` (T-2020).
    func milestoneIsStillProvisional(id: UUID) throws -> Bool {
        let descriptor = FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == id })
        let probe = ModelContext(modelContext.container)
        guard let milestone = try probe.fetch(descriptor).first else { return false }
        return milestone.permanentDisplayId == nil
    }

    // MARK: - Committed display ID probes

    /// Reads the task's committed `permanentDisplayId`. SwiftData has no
    /// per-object refresh, so a transient context is used to read the committed
    /// store value directly, bypassing the registered-object snapshot (T-1061).
    /// Fetch failures are thrown; a missing record returns nil (T-1769).
    func storedTaskDisplayId(id: UUID) throws -> Int? {
        let descriptor = FetchDescriptor<TransitTask>(predicate: #Predicate { $0.id == id })
        return try probe.fetch(descriptor).first?.permanentDisplayId
    }

    /// Milestone companion to `storedTaskDisplayId` (T-1061).
    func storedMilestoneDisplayId(id: UUID) throws -> Int? {
        let descriptor = FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == id })
        return try probe.fetch(descriptor).first?.permanentDisplayId
    }
}

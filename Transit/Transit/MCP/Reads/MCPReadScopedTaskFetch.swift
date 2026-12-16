#if os(macOS)
import Foundation
import SwiftData

/// Loads only the task rows a read by identifier needs, instead of the whole task table (T-2455).
///
/// A read by `displayId`, `displayIds` or `taskIds` depends on other tasks in three ways only:
/// rows that share a requested identifier (duplicate detection), rows that share a matched task's
/// UUID (they stay in the capture, as they do in a whole-table read), and the tasks at the ends of
/// link rows (loaded by `TaskLinkService.graph(in:scopedTo:)`). Everything else keeps the whole-table
/// fetch: filtered lists, portfolio and catalog reads, consolidation previews, and full reads of a
/// task that has consolidation history.
@MainActor
struct MCPReadScopedTaskFetch {
    typealias Fetch = TaskLinkService.TaskFetch

    /// Nil turns scoping off: every read then loads the whole task table.
    let fetch: Fetch?
    let container: ModelContainer

    static let disabledForRedRun = true
    var graphFetch: Fetch { fetch ?? { try $0.fetch($1) } }

    /// The rows for an identifier read, or nil when the read has to load every task.
    func rows(for request: ReadCaptureRequest, in context: ModelContext) throws -> [TransitTask]? {
        if Self.disabledForRedRun { return nil }
        // Canonical milestone records carry a task count; only reads that select no milestone
        // bodies (`selectMilestoneBodies` returns none for task queries) can do without it.
        guard let fetch, let scope = request.taskIdentifierScope, case .tasks(let detail) = request.selection,
              request.completeness == .selectedRead, request.projectSelectors == nil,
              request.consolidationTarget == nil, request.selectMilestoneBodies != nil else { return nil }
        let matched = try matches(scope, in: context, fetch: fetch)
        let ids = Set(matched.map(\.id))
        guard detail == .fullRecord, !ids.isEmpty else { return matched }
        // Consolidation history brings in participants that are not known before the link graph is
        // built. Such tasks are rare, so their full reads keep the whole-table path.
        let hasHistory = try TaskConsolidationSavedCapture(container: container).hasHistory(
            naming: ids, in: context, budget: request.taskLinkBudget ?? TaskLinkGraphBudget())
        return hasHistory ? nil : matched
    }

    private func matches(_ scope: ReadTaskIdentifierScope, in context: ModelContext,
                         fetch: Fetch) throws -> [TransitTask] {
        switch scope {
        case .taskIDs(let ids):
            return try TaskLinkService.tasks(withIDs: ids, in: context, fetch: fetch)
        case .displayIDs(let ids):
            // No nil member: a task without a display ID must never match.
            let wanted: [Int?] = ids.sorted().map { Optional.some($0) }
            var descriptor = FetchDescriptor<TransitTask>(predicate: #Predicate {
                wanted.contains($0.permanentDisplayId)
            })
            descriptor.includePendingChanges = false
            let uuids = Set(try fetch(context, descriptor).map(\.id))
            return try TaskLinkService.tasks(withIDs: uuids, in: context, fetch: fetch)
        }
    }
}
#endif

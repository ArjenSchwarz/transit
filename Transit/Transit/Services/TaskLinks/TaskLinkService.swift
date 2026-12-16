import Foundation
import SwiftData

nonisolated struct TaskLinkSavedDetail: Sendable {
    let source: TaskLinkTaskValue
    let graph: TaskLinkGraphView
    let duplicateResolution: TaskLinkDuplicateResolution
}

/// Saved-only adapters never borrow UI models or save during read/preview.
@MainActor
final class TaskLinkService {
    private let container: ModelContainer

    init(container: ModelContainer) { self.container = container }

    /// A separate bounded owned context; never called by read, preview or graph apply.
    func cleanupExpiredEvidence(evaluationInstant: Date = Date(), limit: Int = 128,
                                budget: TaskLinkGraphBudget = TaskLinkGraphBudget()) throws -> Int {
        try TaskLinkEvidenceMaintenance.cleanup(container: container, instant: evaluationInstant,
                                               limit: limit, budget: budget)
    }

    func savedGraph(budget: TaskLinkGraphBudget = TaskLinkGraphBudget()) throws -> TaskLinkGraphView {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return try Self.graph(in: context, budget: budget)
    }

    func savedDetail(
        for source: UUID, budget: TaskLinkGraphBudget = TaskLinkGraphBudget()
    ) throws -> TaskLinkSavedDetail {
        let graph = try savedGraph(budget: budget)
        guard let matches = graph.tasksById[source], matches.count == 1, let task = matches.first else {
            throw TaskLinkGraphError.ambiguousIdentity
        }
        return try TaskLinkSavedDetail(source: task, graph: graph,
            duplicateResolution: TaskLinkGraph.duplicateResolution(for: source, in: graph, budget: budget))
    }

    /// The caller supplies a clean, fresh owned context for write validation.
    /// Capture uses the same context as the existing read fence when integrated there.
    static func graph(
        in context: ModelContext, capturedTasks: [TransitTask]? = nil, evaluationInstant: Date = Date(),
        budget: TaskLinkGraphBudget = TaskLinkGraphBudget()
    ) throws -> TaskLinkGraphView {
        try budget.check()
        var taskFetch = FetchDescriptor<TransitTask>()
        taskFetch.includePendingChanges = false
        let tasks = try taskValues(capturedTasks ?? context.fetch(taskFetch), budget: budget)
        let edges = try occurrenceValues(in: context, budget: budget)
        let removals = try removalValues(in: context, budget: budget)
        return try TaskLinkGraph.project(tasks: tasks, occurrences: edges, removalEvidence: removals,
                                         evaluationInstant: evaluationInstant, budget: budget)
    }

    typealias TaskFetch = (ModelContext, FetchDescriptor<TransitTask>) throws -> [TransitTask]

    /// The graph for a caller that reports link output only for `selected` tasks. Every link and
    /// removal row is read, but only the tasks that are selected or sit at an end of a link are
    /// loaded. A task's links, diagnostics, duplicate path, cycle membership and blocker assessment
    /// depend only on link rows and the tasks at their ends, so for the selected tasks this equals
    /// the whole-store graph. Entries for other tasks are incomplete and must not be reported.
    static func graph(
        in context: ModelContext, scopedTo selected: Set<UUID>, evaluationInstant: Date = Date(),
        budget: TaskLinkGraphBudget = TaskLinkGraphBudget(), fetchTasks: TaskFetch = { try $0.fetch($1) }
    ) throws -> TaskLinkGraphView {
        try budget.check()
        let edges = try occurrenceValues(in: context, budget: budget)
        let removals = try removalValues(in: context, budget: budget)
        let ids = edges.reduce(into: selected) { $0.insert($1.source); $0.insert($1.target) }
        let population = try tasks(withIDs: ids, in: context, fetch: fetchTasks)
        return try TaskLinkGraph.project(tasks: taskValues(population, budget: budget), occurrences: edges,
                                         removalEvidence: removals, evaluationInstant: evaluationInstant,
                                         budget: budget)
    }

    /// Every saved task row whose UUID is in `ids`, including rows that share a UUID.
    static func tasks(withIDs ids: Set<UUID>, in context: ModelContext, fetch: TaskFetch) throws -> [TransitTask] {
        let ordered = ids.sorted { $0.uuidString < $1.uuidString }
        var rows: [TransitTask] = []
        for start in stride(from: 0, to: ordered.count, by: 256) {
            let chunk = Array(ordered[start..<min(start + 256, ordered.count)])
            var descriptor = FetchDescriptor<TransitTask>(predicate: #Predicate { chunk.contains($0.id) })
            descriptor.includePendingChanges = false
            rows += try fetch(context, descriptor)
        }
        return rows
    }

    private static func taskValues(_ tasks: [TransitTask], budget: TaskLinkGraphBudget) throws -> [TaskLinkTaskValue] {
        try tasks.map { task in
            try budget.check()
            return try TaskLinkTaskValue(physicalKey: key(task), id: task.id, name: task.name,
                                         status: task.statusRawValue)
        }
    }

    private static func occurrenceValues(
        in context: ModelContext, budget: TaskLinkGraphBudget
    ) throws -> [TaskLinkOccurrenceValue] {
        var fetch = FetchDescriptor<TaskLinkOccurrence>()
        fetch.includePendingChanges = false
        return try context.fetch(fetch).map { row in
            try budget.check()
            return try TaskLinkOccurrenceValue(physicalKey: key(row), id: row.id, kind: row.kindRawValue,
                source: row.sourceTaskID, target: row.targetTaskID, createdAt: row.createdAt)
        }
    }

    private static func removalValues(
        in context: ModelContext, budget: TaskLinkGraphBudget
    ) throws -> [TaskLinkRemovalValue] {
        var fetch = FetchDescriptor<TaskLinkRemovalEvidence>()
        fetch.includePendingChanges = false
        return try context.fetch(fetch).map { row in
            try budget.check()
            return try TaskLinkRemovalValue(physicalKey: key(row), id: row.id, edgeId: row.edgeId,
                kind: row.kindRawValue, source: row.sourceTaskID, target: row.targetTaskID, createdAt: row.createdAt,
                occurrenceRevision: row.occurrenceRevision, removedAt: row.removedAt)
        }
    }

    private static func key(_ model: some PersistentModel) throws -> Data {
        try JSONEncoder().encode(model.persistentModelID)
    }
}

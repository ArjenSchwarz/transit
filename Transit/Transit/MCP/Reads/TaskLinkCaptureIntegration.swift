#if os(macOS)
import Foundation
import SwiftData

@MainActor struct ReadCaptureFetchedEntities {
    let tasks: [TransitTask]
    let milestones: [Milestone]
    let tasksCaptured: Bool
    /// UUIDs of the fetched rows when only an identifier read's rows were loaded; nil for the whole table.
    var scopedTaskIDs: Set<UUID>?
    /// Loads the link-endpoint tasks of a scoped read.
    var fetchScopedTasks: TaskLinkService.TaskFetch = { try $0.fetch($1) }
}

@MainActor
enum TaskLinkCaptureIntegration {
    static func graph(
        _ request: ReadCaptureRequest, in context: ModelContext,
        _ entities: ReadCaptureFetchedEntities, at instant: Date
    ) throws -> TaskLinkGraphView? {
        switch request.selection {
        case .tasks, .portfolio:
            guard entities.tasksCaptured else { return nil }
            let budget = request.taskLinkBudget ?? TaskLinkGraphBudget()
            if let selected = entities.scopedTaskIDs {
                return try TaskLinkService.graph(in: context, scopedTo: selected, evaluationInstant: instant,
                                                 budget: budget, fetchTasks: entities.fetchScopedTasks)
            }
            return try TaskLinkService.graph(in: context, capturedTasks: entities.tasks, evaluationInstant: instant,
                                             budget: budget)
        case .projects, .projectCatalog, .milestones: return nil
        }
    }
}
extension ReadCaptureRequest {
    @MainActor
    func taskBodyKeys(_ values: [ReadTaskSelectionValue], graph: TaskLinkGraphView?) throws -> Set<LocalRecordKey> {
        let keys = try selectTaskBodies?(values) ?? Set(values.map(\.physicalKey))
        guard let options = taskLinkOptions else { return keys }
        let budget = taskLinkBudget ?? TaskLinkGraphBudget()
        return try Set(values.compactMap { task in
            try budget.check()
            guard keys.contains(task.physicalKey), try options.matches(task.id, graph: graph, budget: budget)
            else { return nil }
            return task.physicalKey
        })
    }

}
#endif

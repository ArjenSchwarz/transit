#if os(macOS)
import Foundation
import SwiftData

/// Which tasks and milestones belong to each project and milestone, taken from
/// the to-one side of the rows a capture already fetched.
///
/// A capture must not resolve both sides of an inverse relationship in its
/// context: SwiftData then never releases the context, and every read keeps
/// one more copy of the store in memory (T-2455). When the rows were fetched,
/// the lists are grouped from their `project` / `milestone`. When they were
/// not, the to-many side is read instead, which is safe because nothing then
/// walks those rows' to-one side.
///
/// The grouped lists are complete only because a capture fetches every saved
/// task and milestone. A capture that fetches a subset must not build its
/// lists this way: tasks outside the subset would silently drop out. Reads by
/// identifier (`MCPReadScopedTaskFetch`) therefore get empty task lists.
/// List order is the fetch order; callers must not rely on it.
@MainActor
struct MCPReadMembership {
    typealias Key = (any PersistentModel) throws -> LocalRecordKey
    private typealias Lists = [LocalRecordKey: [LocalRecordKey]]

    private var tasksByProject: Lists?
    private var tasksByMilestone: Lists?
    private var milestonesByProject: Lists?

    /// No rows fetched: every list falls back to the to-many side.
    init() {}

    init(_ entities: ReadCaptureFetchedEntities, milestonesFetched: Bool, key: Key) throws {
        if entities.scopedTaskIDs != nil {
            // An identifier read loads a few rows and never reports task lists: leave them empty
            // instead of grouping a partial set or reading the to-many side.
            tasksByProject = [:]
            tasksByMilestone = [:]
        } else if entities.tasksCaptured {
            var byProject: Lists = [:]
            var byMilestone: Lists = [:]
            for task in entities.tasks {
                let taskKey = try key(task)
                if let project = task.project { byProject[try key(project), default: []].append(taskKey) }
                if let milestone = task.milestone { byMilestone[try key(milestone), default: []].append(taskKey) }
            }
            tasksByProject = byProject
            tasksByMilestone = byMilestone
        }
        if milestonesFetched {
            var byProject: Lists = [:]
            for milestone in entities.milestones {
                guard let project = milestone.project else { continue }
                byProject[try key(project), default: []].append(try key(milestone))
            }
            milestonesByProject = byProject
        }
    }

    func taskKeys(of project: Project, key: Key) throws -> [LocalRecordKey] {
        if let tasksByProject { return tasksByProject[try key(project)] ?? [] }
        return try (project.tasks ?? []).map { try key($0) }
    }

    func milestoneKeys(of project: Project, key: Key) throws -> [LocalRecordKey] {
        if let milestonesByProject { return milestonesByProject[try key(project)] ?? [] }
        return try (project.milestones ?? []).map { try key($0) }
    }

    func taskKeys(of milestone: Milestone, key: Key) throws -> [LocalRecordKey] {
        if let tasksByMilestone { return tasksByMilestone[try key(milestone)] ?? [] }
        return try (milestone.tasks ?? []).map { try key($0) }
    }
}
#endif

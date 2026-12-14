import AppIntents
import Foundation

struct TaskEntityQuery: EntityQuery {
    @Dependency
    private var taskService: TaskService

    @MainActor
    func entities(for identifiers: [String]) async throws -> [TaskEntity] {
        try Self.entities(for: identifiers, taskService: taskService)
    }

    @MainActor
    func suggestedEntities() async throws -> [TaskEntity] {
        try Self.suggestedEntities(taskService: taskService)
    }

    @MainActor
    static func entities(
        for identifiers: [String],
        taskService: TaskService,
        taskFetcher: (any TaskFetching)? = nil
    ) throws -> [TaskEntity] {
        if identifiers.isEmpty {
            return []
        }

        var wantedIDs = Set<UUID>()
        wantedIDs.reserveCapacity(identifiers.count)
        for identifier in identifiers {
            if let uuid = UUID(uuidString: identifier) {
                wantedIDs.insert(uuid)
            }
        }

        if wantedIDs.isEmpty {
            return []
        }

        let tasks = try (taskFetcher ?? taskService).fetchAllTasks()
        let matchingTasks = tasks.filter { wantedIDs.contains($0.id) }
        return entities(from: matchingTasks)
    }

    @MainActor
    static func suggestedEntities(
        taskService: TaskService,
        taskFetcher: (any TaskFetching)? = nil
    ) throws -> [TaskEntity] {
        let tasks = try (taskFetcher ?? taskService).fetchAllTasks()
        if tasks.isEmpty {
            return []
        }

        // Convert lazily in recency order and stop at 10 valid entities, so tasks whose project
        // has not synced yet (and are skipped) do not use up suggestion slots.
        let sorted = tasks.sorted { $0.lastStatusChangeDate > $1.lastStatusChangeDate }
        var entities: [TaskEntity] = []
        for task in sorted {
            if let entity = try? TaskEntity.from(task) {
                entities.append(entity)
                if entities.count == 10 { break }
            }
        }
        return entities
    }

    static func entities(from tasks: [TransitTask]) -> [TaskEntity] {
        if tasks.isEmpty {
            return []
        }

        var entities: [TaskEntity] = []
        entities.reserveCapacity(tasks.count)
        for task in tasks {
            if let entity = try? TaskEntity.from(task) {
                entities.append(entity)
            }
        }
        return entities
    }
}

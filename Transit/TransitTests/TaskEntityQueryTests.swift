import Foundation
import SwiftData
import Testing
@testable import Transit

@MainActor @Suite(.serialized)
struct TaskEntityQueryTests {
    @MainActor
    private struct TestEnv {
        let testContainer: TestModelContainer
        let taskService: TaskService

        var context: ModelContext { testContainer.context }
    }

    private func makeEnv() throws -> TestEnv {
        let testContainer = try TestModelContainer()
        let store = InMemoryCounterStore()
        let allocator = DisplayIDAllocator(store: store)
        return TestEnv(
            testContainer: testContainer,
            taskService: TaskService(modelContext: testContainer.context, displayIDAllocator: allocator)
        )
    }

    private func makeProject(in context: ModelContext, name: String = "Project") -> Project {
        let project = Project(name: name, description: "desc", gitRepo: nil, colorHex: "#abcabc")
        context.insert(project)
        return project
    }

    private func makeTask(
        in context: ModelContext,
        project: Project,
        name: String,
        displayID: Int,
        lastChange: Date
    ) -> TransitTask {
        let task = TransitTask(name: name, type: .feature, project: project, displayID: .permanent(displayID))
        StatusEngine.initializeNewTask(task)
        task.lastStatusChangeDate = lastChange
        context.insert(task)
        return task
    }

    @Test func entitiesForIdentifiersResolvesUUIDs() throws {
        let env = try makeEnv()
        let project = makeProject(in: env.context)
        let first = makeTask(in: env.context, project: project, name: "First", displayID: 1, lastChange: .now)
        _ = makeTask(in: env.context, project: project, name: "Second", displayID: 2, lastChange: .now)

        let entities = try TaskEntityQuery.entities(
            for: [first.id.uuidString, UUID().uuidString, "invalid"],
            taskService: env.taskService
        )

        #expect(entities.count == 1)
        #expect(entities.first?.taskId == first.id)
    }

    @Test func entitiesForIdentifiersSkipsTasksMissingProject() throws {
        let env = try makeEnv()
        let project = makeProject(in: env.context)
        let task = makeTask(in: env.context, project: project, name: "Synced", displayID: 10, lastChange: .now)
        task.project = nil

        let entities = try TaskEntityQuery.entities(for: [task.id.uuidString], taskService: env.taskService)
        #expect(entities.isEmpty)
    }

    /// Seeds `count` tasks named "Task <index>", a higher index being more recent, and returns
    /// the suggested entity names. `missingProject` picks the tasks left without a project.
    private func suggestedNames(
        taskCount: Int,
        missingProject: (Int) -> Bool = { _ in false }
    ) throws -> [String] {
        let env = try makeEnv()
        let project = makeProject(in: env.context)
        let base = Date.now

        for index in 0..<taskCount {
            let task = makeTask(
                in: env.context,
                project: project,
                name: "Task \(index)",
                displayID: index + 1,
                lastChange: base.addingTimeInterval(TimeInterval(index))
            )
            if missingProject(index) { task.project = nil }
        }

        return try TaskEntityQuery.suggestedEntities(taskService: env.taskService).map(\.name)
    }

    private func taskNames(_ indices: [Int]) -> [String] {
        indices.map { "Task \($0)" }
    }

    @Test func suggestedEntitiesReturnsMostRecentTen() throws {
        let names = try suggestedNames(taskCount: 12)

        #expect(names == taskNames([11, 10, 9, 8, 7, 6, 5, 4, 3, 2]))
    }

    // T-2081: nil-project tasks among the newest must not consume suggestion slots.
    @Test func suggestedEntitiesSkipsNewestTasksMissingProjectBeforeCapping() throws {
        let names = try suggestedNames(taskCount: 12) { $0 >= 8 }

        #expect(names == taskNames([7, 6, 5, 4, 3, 2, 1, 0]))
    }

    // T-2081: the 10-item cap still applies when skipped tasks are mixed in with valid ones.
    @Test func suggestedEntitiesCapsAtTenAfterSkippingTasksMissingProject() throws {
        let names = try suggestedNames(taskCount: 16) { $0 % 4 == 3 }

        #expect(names == taskNames([14, 13, 12, 10, 9, 8, 6, 5, 4, 2]))
    }

    @Test func suggestedEntitiesIsEmptyWhenEveryTaskIsMissingProject() throws {
        let names = try suggestedNames(taskCount: 12) { _ in true }

        #expect(names.isEmpty)
    }
}

import AppIntents
import Foundation
import SwiftData
import Testing
@testable import Transit

@MainActor @Suite(.serialized)
struct TaskCreationResultTests {
    private func makeTask(
        in context: ModelContext,
        name: String = "Task",
        type: TaskType = .feature,
        displayID: Int = 7
    ) -> TransitTask {
        let project = Project(name: "Project", description: "desc", gitRepo: nil, colorHex: "#123123")
        context.insert(project)

        let task = TransitTask(name: name, type: type, project: project, displayID: .permanent(displayID))
        StatusEngine.initializeNewTask(task)
        context.insert(task)
        return task
    }

    @Test func fromTaskMapsRequiredFields() throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let task = makeTask(in: context, name: "Map me", type: .bug, displayID: 33)

        let result = try TaskCreationResult.from(task)

        #expect(result.id == task.id.uuidString)
        #expect(result.taskId == task.id)
        #expect(result.displayId == 33)
        #expect(result.status == "idea")
        #expect(result.projectId == task.project?.id)
        #expect(result.projectName == task.project?.name)
        #expect(result.name == "Map me")
    }

    @Test func fromTaskThrowsWhenProjectIsMissing() throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let task = makeTask(in: context)
        task.project = nil

        #expect(throws: VisualIntentError.self) {
            _ = try TaskCreationResult.from(task)
        }
    }

    // T-1242 regression: the visual AddTaskIntent returns this entity, and
    // Shortcuts/result UIs render `displayRepresentation`. The title MUST be
    // the task name (not the project name) so the user sees the task that was
    // just created. The project name belongs in the subtitle as context.
    @Test func displayRepresentationUsesTaskNameAsTitle() throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let task = makeTask(in: context, name: "Investigate flaky test", type: .bug, displayID: 42)

        let result = try TaskCreationResult.from(task)
        let representation = result.displayRepresentation

        let title = String(localized: representation.title)
        #expect(title == "Investigate flaky test")

        // Supporting context (project / display ID / status) should still be
        // present in the subtitle so the user can verify what was created.
        let subtitle = representation.subtitle.map { String(localized: $0) } ?? ""
        #expect(subtitle.contains(task.project?.name ?? ""))
        #expect(subtitle.contains("T-42"))
        #expect(subtitle.localizedCaseInsensitiveContains("idea"))
    }

    // T-2239: subtitle must use the user-facing status label, not capitalized raw values.
    private func subtitle(status: String) -> String {
        let result = TaskCreationResult(
            id: UUID().uuidString, taskId: UUID(), displayId: 5, name: "N", status: status,
            projectId: UUID(), projectName: "Proj"
        )
        return result.displayRepresentation.subtitle.map { String(localized: $0) } ?? ""
    }

    @Test func displayRepresentationUsesCanonicalStatusLabels() {
        #expect(subtitle(status: "in-progress") == "Proj • T-5 • In Progress")
        #expect(subtitle(status: "ready-for-review") == "Proj • T-5 • Ready for Review")
        #expect(subtitle(status: "ready-for-implementation") == "Proj • T-5 • Ready for Implementation")
    }

    @Test func displayRepresentationFallsBackForUnknownStatus() {
        #expect(subtitle(status: "on-hold") == "Proj • T-5 • On Hold")
    }

    /// Seeds `count` tasks named "Task <index>", a higher index being newer, and returns the
    /// suggested result names. `missingProject` picks the tasks left without a project.
    private func suggestedNames(
        taskCount: Int,
        missingProject: (Int) -> Bool = { _ in false }
    ) throws -> [String] {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let taskService = TaskService(
            modelContext: context,
            displayIDAllocator: DisplayIDAllocator(store: InMemoryCounterStore())
        )
        let base = Date.now

        for index in 0..<taskCount {
            let task = makeTask(in: context, name: "Task \(index)", displayID: index + 1)
            task.creationDate = base.addingTimeInterval(TimeInterval(index))
            if missingProject(index) { task.project = nil }
        }

        return try TaskCreationResultQuery.suggestedEntities(taskService: taskService).map(\.name)
    }

    private func taskNames(_ indices: [Int]) -> [String] {
        indices.map { "Task \($0)" }
    }

    @Test func suggestedEntitiesReturnsNewestTen() throws {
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

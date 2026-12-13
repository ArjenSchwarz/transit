import AppIntents
import Foundation
import SwiftData
import Testing
@testable import Transit

@MainActor @Suite(.serialized)
struct TaskEntityTests {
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

        let entity = try TaskEntity.from(task)

        #expect(entity.id == task.id.uuidString)
        #expect(entity.taskId == task.id)
        #expect(entity.displayId == 33)
        #expect(entity.name == "Map me")
        #expect(entity.status == task.statusRawValue)
        #expect(entity.type == "bug")
        #expect(entity.projectId == task.project?.id)
        #expect(entity.projectName == task.project?.name)
        #expect(entity.completionDate == nil)
    }

    @Test func fromTaskThrowsWhenProjectIsMissing() throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let task = makeTask(in: context)
        task.project = nil

        #expect(throws: VisualIntentError.self) {
            _ = try TaskEntity.from(task)
        }
    }

    // T-2239: subtitle must use the user-facing status label, not capitalized raw values.
    private func subtitle(status: String) -> String {
        let entity = TaskEntity(
            id: UUID().uuidString, taskId: UUID(), displayId: 1, name: "N", status: status,
            type: "bug", projectId: UUID(), projectName: "P", lastStatusChangeDate: Date(), completionDate: nil
        )
        return entity.displayRepresentation.subtitle.map { String(localized: $0) } ?? ""
    }

    @Test func displayRepresentationUsesCanonicalStatusLabels() {
        #expect(subtitle(status: "in-progress") == "Bug • In Progress")
        #expect(subtitle(status: "ready-for-review") == "Bug • Ready for Review")
        #expect(subtitle(status: "ready-for-implementation") == "Bug • Ready for Implementation")
        #expect(subtitle(status: "idea") == "Bug • Idea")
    }

    @Test func displayRepresentationFallsBackForUnknownStatus() {
        #expect(subtitle(status: "on-hold") == "Bug • On Hold")
    }
}

import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2018 regressions for a task-edit project UUID whose model disappeared
/// from the editor's observed project list before Save.
@MainActor @Suite(.serialized)
struct TaskEditProjectResolutionTests {

    @Test func changedProjectWithoutResolvedModelFailsWithoutSavingAnyEdits() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let baseline = TaskEditSnapshot(task: task)

        var edited = baseline
        edited.name = "Edit that must not persist"
        edited.projectID = UUID()
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        #expect(merge.changedFields == [.name, .project])
        #expect(throws: TaskEditApplier.Error.projectNotResolved) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, project: nil)
            }
        }

        #expect(task.name == baseline.name)
        #expect(task.project?.id == env.project.id)
        #expect(task.milestone == nil)
    }

    @Test func changedProjectWithMismatchedModelFailsWithoutSavingAnyEdits() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let selectedProject = Project(name: "Selected", description: "", gitRepo: nil, colorHex: "#00FF00")
        let wrongProject = Project(name: "Wrong", description: "", gitRepo: nil, colorHex: "#0000FF")
        env.context.insert(selectedProject)
        env.context.insert(wrongProject)
        try env.context.save()

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.name = "Edit that must not persist"
        edited.projectID = selectedProject.id
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        #expect(merge.changedFields == [.name, .project])
        #expect(throws: TaskEditApplier.Error.projectNotResolved) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, project: wrongProject)
            }
        }

        #expect(task.name == baseline.name)
        #expect(task.project?.id == env.project.id)
        #expect(task.milestone == nil)
    }

    // MARK: - T-2349 peer-deleted target project

    /// Expected: a project deleted by a peer before Save fails the whole atomic
    /// edit. The editing context still holds a registered copy of the project.
    @Test func changedProjectDeletedByPeerFailsWithoutSavingAnyEdits() async throws {
        try await assertPeerDeletedProjectRejected(localUnsavedEdit: false)
    }

    /// Same, when the editing context also holds an unsaved edit to the project.
    @Test func changedProjectDeletedByPeerWithLocalEditFailsWithoutSavingAnyEdits() async throws {
        try await assertPeerDeletedProjectRejected(localUnsavedEdit: true)
    }

    private func assertPeerDeletedProjectRejected(localUnsavedEdit: Bool) async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let target = Project(name: "Target", description: "", gitRepo: nil, colorHex: "#00FF00")
        env.context.insert(target)
        try env.context.save()
        let targetID = target.id

        let peer = ModelContext(env.context.container)
        let peerTarget = try #require(try peer.fetch(
            FetchDescriptor<Project>(predicate: #Predicate { $0.id == targetID })
        ).first)
        peer.delete(peerTarget)
        try peer.save()

        if localUnsavedEdit { target.name = "Unsaved local rename" }

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.name = "Edit that must not persist"
        edited.projectID = targetID
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        #expect(throws: TaskService.Error.projectNotFound) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, project: target)
            }
        }

        #expect(task.name == baseline.name)
        #expect(task.project?.id == env.project.id)
        let committed = try ModelContext(env.context.container).fetch(FetchDescriptor<TransitTask>())
        #expect(committed.first?.project?.id == env.project.id)
        #expect(committed.first?.name == baseline.name)
    }

    @Test func changedProjectToLiveProjectStillSucceeds() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let target = Project(name: "Target", description: "", gitRepo: nil, colorHex: "#00FF00")
        env.context.insert(target)

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.projectID = target.id
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        try env.context.saveOrRollback {
            try env.apply(merge, edited: edited, to: task, project: target)
        }
        #expect(task.project?.id == target.id)
    }

    @Test func vanishedProjectSelectionBlocksSaveAndProvidesVisibleAccessibleRecovery() {
        let selection = UUID()
        let state = TaskEditProjectSelectionState(
            selectedProjectID: selection,
            resolvedProjectID: nil
        )
        let message = "The selected project is no longer available. Choose another project and try again."

        #expect(state.isResolved == false)
        #expect(state.errorMessage == message)
        #expect(state.recoveryMessage == message)
        #expect(state.recoveryAccessibilityLabel == "Project selection error. \(message)")
        #expect(state.recoveryAccessibilityHint == "Select an available project to enable Save.")
    }

    @Test func resolvedProjectSelectionCanSaveAndHidesRecoveryGuidance() {
        let selection = UUID()
        let state = TaskEditProjectSelectionState(
            selectedProjectID: selection,
            resolvedProjectID: selection
        )

        #expect(state.isResolved)
        #expect(state.recoveryMessage == nil)
        #expect(state.recoveryAccessibilityLabel == nil)
        #expect(state.recoveryAccessibilityHint == nil)
    }

    @Test func unchangedProjectDoesNotRequireAResolvedModelParameter() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let baseline = TaskEditSnapshot(task: task)

        var edited = baseline
        edited.priority = .high
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        try env.context.saveOrRollback {
            try env.apply(merge, edited: edited, to: task, project: nil)
        }

        #expect(task.priority == .high)
        #expect(task.project?.id == env.project.id)
    }
}

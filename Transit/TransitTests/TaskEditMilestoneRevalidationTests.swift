import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2128: Task Edit must revalidate a newly selected milestone at save time.
/// A milestone closed or deleted after selection (here by a different
/// `ModelContext`, so the editor's registered copy is stale) is rejected, while
/// an unchanged, already-assigned closed milestone is preserved (T-415).
@MainActor @Suite(.serialized)
struct TaskEditMilestoneRevalidationTests {

    private func mergeSelecting(_ milestone: Milestone, on task: TransitTask) -> (TaskEditMerge, TaskEditSnapshot) {
        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.name = "Edit that must not persist"
        edited.milestoneID = milestone.id
        return (TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task)), edited)
    }

    @Test(arguments: [MilestoneStatus.done, .abandoned])
    func milestoneClosedByPeerBeforeSaveIsRejected(status: MilestoneStatus) async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await env.makeMilestone()
        let (merge, edited) = mergeSelecting(milestone, on: task)

        try env.peerClose(milestone, to: status)

        #expect(throws: TaskService.Error.milestoneNotOpen) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, project: env.project, milestone: milestone)
            }
        }
        #expect(task.milestone == nil)
        #expect(task.name == "Original name")
        let committed = try ModelContext(env.context.container).fetch(FetchDescriptor<TransitTask>())
        #expect(committed.first?.milestone == nil)
    }

    @Test func milestoneClosedLocallyBeforeSaveIsRejected() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await env.makeMilestone()
        let (merge, edited) = mergeSelecting(milestone, on: task)

        try env.milestoneService.updateStatus(milestone, to: .done)

        #expect(throws: TaskService.Error.milestoneNotOpen) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, project: env.project, milestone: milestone)
            }
        }
        #expect(task.milestone == nil)
    }

    @Test func milestoneDeletedByPeerBeforeSaveIsRejected() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await env.makeMilestone()
        let (merge, edited) = mergeSelecting(milestone, on: task)

        try env.peerChange(milestone) { peer, copy in peer.delete(copy) }

        #expect(throws: TaskService.Error.milestoneNotOpen) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, project: env.project, milestone: milestone)
            }
        }
        #expect(task.milestone == nil)
        #expect(task.name == "Original name")
    }

    @Test func openMilestoneSelectionStillSucceeds() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await env.makeMilestone()
        let (merge, edited) = mergeSelecting(milestone, on: task)

        try env.context.saveOrRollback {
            try env.apply(merge, edited: edited, to: task, project: env.project, milestone: milestone)
        }
        #expect(task.milestone?.id == milestone.id)
    }

    @Test func unchangedClosedMilestoneIsPreserved() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await env.makeMilestone()
        try env.milestoneService.setMilestone(milestone, on: task)
        try env.milestoneService.updateStatus(milestone, to: .done)

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.name = "Renamed"
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))
        #expect(!merge.changed(.milestone))

        try env.context.saveOrRollback {
            try env.apply(merge, edited: edited, to: task, project: env.project, milestone: milestone)
        }
        #expect(task.name == "Renamed")
        #expect(task.milestone?.id == milestone.id)
    }

    @Test func clearingAClosedMilestoneIsAllowed() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await env.makeMilestone()
        try env.milestoneService.setMilestone(milestone, on: task)
        try env.milestoneService.updateStatus(milestone, to: .done)

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.milestoneID = nil
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        try env.context.saveOrRollback {
            try env.apply(merge, edited: edited, to: task, project: env.project, milestone: nil)
        }
        #expect(task.milestone == nil)
    }

    /// "Changed" is relative to the editor's baseline. Another writer on the
    /// shared context assigned the same milestone, which then closed, so the
    /// editor's identical selection attaches nothing new and must not be rejected.
    @Test func selectionTheTaskAlreadyHoldsIsNotRevalidated() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await env.makeMilestone()

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.name = "Renamed"
        edited.milestoneID = milestone.id

        try env.milestoneService.setMilestone(milestone, on: task)
        try env.milestoneService.updateStatus(milestone, to: .done)
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))
        #expect(merge.changed(.milestone))
        #expect(!merge.hasConflicts)

        try env.context.saveOrRollback {
            try env.apply(merge, edited: edited, to: task, milestone: milestone)
        }
        #expect(task.name == "Renamed")
        #expect(task.milestone?.id == milestone.id)
    }

    /// The live-value comparison must not let a closed milestone replace a
    /// different one the task already holds.
    @Test func closedMilestoneReplacingAnotherIsRejected() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let current = try await env.makeMilestone(named: "Current")
        let selected = try await env.makeMilestone()
        try env.milestoneService.setMilestone(current, on: task)
        let (merge, edited) = mergeSelecting(selected, on: task)

        try env.peerClose(selected, to: .done)

        #expect(throws: TaskService.Error.milestoneNotOpen) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, milestone: selected)
            }
        }
        #expect(task.milestone?.id == current.id)
        #expect(task.name == "Original name")
    }

    /// The validator reads the task's project after `changeProject` has run, so
    /// a milestone of the new project is accepted in the same edit.
    @Test func openMilestoneOfNewProjectSavesWithTheProjectChange() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let target = try env.makeSavedProject()
        let milestone = try await env.makeMilestone(in: target)

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.projectID = target.id
        edited.milestoneID = milestone.id
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        try env.context.saveOrRollback {
            try env.apply(merge, edited: edited, to: task, project: target, milestone: milestone)
        }
        #expect(task.project?.id == target.id)
        #expect(task.milestone?.id == milestone.id)
    }

    @Test func milestoneOfOldProjectIsRejectedWithTheProjectChange() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let target = try env.makeSavedProject()
        let milestone = try await env.makeMilestone()

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.projectID = target.id
        edited.milestoneID = milestone.id
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        #expect(throws: TaskService.Error.milestoneProjectMismatch) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, project: target, milestone: milestone)
            }
        }
        #expect(TaskEditSnapshot(task: task) == baseline)
    }
}

/// T-2128: a rejected milestone leaves nothing behind, and an edit to a task
/// that was deleted elsewhere is rejected before anything is written.
@MainActor @Suite(.serialized)
struct TaskEditMilestoneRejectionTests {

    @Test func rejectedMilestoneRollsBackEveryEditedField() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let target = try env.makeSavedProject()
        let milestone = try await env.makeMilestone(in: target)

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.name = "Edited name"
        edited.description = "Edited description"
        edited.type = .bug
        edited.priority = .high
        edited.status = .inProgress
        edited.projectID = target.id
        edited.milestoneID = milestone.id
        edited.metadata = ["branch": "edited"]
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))
        #expect(Set(merge.changedFields) == Set(TaskEditField.allCases))

        try env.peerClose(milestone, to: .done)

        #expect(throws: TaskService.Error.milestoneNotOpen) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, project: target, milestone: milestone)
            }
        }
        #expect(TaskEditSnapshot(task: task) == baseline)
        #expect(!env.context.hasChanges)
        let committed = try #require(
            try ModelContext(env.context.container).fetch(FetchDescriptor<TransitTask>()).first
        )
        #expect(TaskEditSnapshot(task: committed) == baseline)
    }

    /// Pins existing behaviour: `MilestoneService.setMilestone` already threw
    /// this error before T-2128, and the new check must not let it through.
    @Test func milestoneForTaskWithoutProjectIsRejected() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await env.makeMilestone()

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.milestoneID = milestone.id
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))
        task.project = nil

        #expect(throws: MilestoneService.Error.projectRequired) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, milestone: milestone)
            }
        }
        #expect(task.milestone == nil)
    }

    /// A task deleted elsewhere has no context, so no edit to it can be saved.
    @Test func deletedTaskRejectsANameOnlyEdit() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.name = "Renamed"
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        try env.deleteAndSave(task)

        #expect(throws: TaskService.Error.taskNotFound) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task)
            }
        }
        try env.expectNoTaskAnywhere()
    }

    /// Both changes write a relationship, which would put the deleted task back
    /// into the context if the rejection came after them.
    @Test func deletedTaskRejectsProjectAndMilestoneChanges() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let target = try env.makeSavedProject()
        let milestone = try await env.makeMilestone(in: target)

        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.projectID = target.id
        edited.milestoneID = milestone.id
        let merge = TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task))

        try env.deleteAndSave(task)

        #expect(throws: TaskService.Error.taskNotFound) {
            try env.context.saveOrRollback {
                try env.apply(merge, edited: edited, to: task, project: target, milestone: milestone)
            }
        }
        try env.expectNoTaskAnywhere()
    }

    @Test func actionableFailuresGetTheirOwnSaveFailureMessage() {
        let milestoneMessage = "The selected milestone is no longer available. Choose another milestone and save again."
        let genericMessage = "Could not save task. Please try again."
        let deletedMessage = "This task no longer exists, so it cannot be saved."

        #expect(TaskEditApplier.saveFailureMessage(for: TaskService.Error.milestoneNotOpen) == milestoneMessage)
        #expect(TaskEditApplier.saveFailureMessage(for: TaskService.Error.milestoneProjectMismatch) == milestoneMessage)
        #expect(TaskEditApplier.saveFailureMessage(for: MilestoneService.Error.projectMismatch) == genericMessage)
        #expect(TaskEditApplier.saveFailureMessage(for: TaskService.Error.taskNotFound) == deletedMessage)
        #expect(TaskEditApplier.saveFailureMessage(for: MilestoneService.Error.projectRequired) == genericMessage)
    }
}

// MARK: - Fixture helpers

extension TaskEditTestEnv {
    fileprivate func makeMilestone(named name: String = "M1", in project: Project? = nil) async throws -> Milestone {
        try await milestoneService.createMilestone(name: name, description: nil, project: project ?? self.project)
    }

    /// Deletes `task` the way a writer elsewhere would, leaving the caller's
    /// reference without a model context.
    fileprivate func deleteAndSave(_ task: TransitTask) throws {
        context.delete(task)
        try context.save()
        try #require(task.modelContext == nil)
    }

    /// The deleted task is neither pending in the editor context nor committed.
    fileprivate func expectNoTaskAnywhere() throws {
        #expect(!context.hasChanges)
        #expect(try context.fetch(FetchDescriptor<TransitTask>()).isEmpty)
        #expect(try ModelContext(context.container).fetch(FetchDescriptor<TransitTask>()).isEmpty)
    }

    fileprivate func makeSavedProject() throws -> Project {
        let target = Project(name: "Target", description: "", gitRepo: nil, colorHex: "#00FF00")
        context.insert(target)
        try context.save()
        return target
    }

    /// Commits a change to `milestone` from a different `ModelContext`, leaving
    /// the editor's registered copy stale.
    fileprivate func peerChange(_ milestone: Milestone, _ change: (ModelContext, Milestone) -> Void) throws {
        let id = milestone.id
        let peer = ModelContext(context.container)
        let copy = try #require(try peer.fetch(
            FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == id })
        ).first)
        change(peer, copy)
        try peer.save()
    }

    fileprivate func peerClose(_ milestone: Milestone, to status: MilestoneStatus) throws {
        try peerChange(milestone) { _, copy in copy.statusRawValue = status.rawValue }
    }
}

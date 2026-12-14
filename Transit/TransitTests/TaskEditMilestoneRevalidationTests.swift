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

    private func makeMilestone(_ env: TaskEditTestEnv) async throws -> Milestone {
        try await env.milestoneService.createMilestone(name: "M1", description: nil, project: env.project)
    }

    private func mergeSelecting(_ milestone: Milestone, on task: TransitTask) -> (TaskEditMerge, TaskEditSnapshot) {
        let baseline = TaskEditSnapshot(task: task)
        var edited = baseline
        edited.name = "Edit that must not persist"
        edited.milestoneID = milestone.id
        return (TaskEditMerge(original: baseline, edited: edited, live: TaskEditSnapshot(task: task)), edited)
    }

    private func peerClose(_ milestone: Milestone, to status: MilestoneStatus, in env: TaskEditTestEnv) throws {
        let id = milestone.id
        let peer = ModelContext(env.context.container)
        let peerMilestone = try #require(try peer.fetch(
            FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == id })
        ).first)
        peerMilestone.statusRawValue = status.rawValue
        try peer.save()
    }

    @Test(arguments: [MilestoneStatus.done, .abandoned])
    func milestoneClosedByPeerBeforeSaveIsRejected(status: MilestoneStatus) async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await makeMilestone(env)
        let (merge, edited) = mergeSelecting(milestone, on: task)

        try peerClose(milestone, to: status, in: env)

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
        let milestone = try await makeMilestone(env)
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
        let milestone = try await makeMilestone(env)
        let (merge, edited) = mergeSelecting(milestone, on: task)

        let id = milestone.id
        let peer = ModelContext(env.context.container)
        let peerMilestone = try #require(try peer.fetch(
            FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == id })
        ).first)
        peer.delete(peerMilestone)
        try peer.save()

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
        let milestone = try await makeMilestone(env)
        let (merge, edited) = mergeSelecting(milestone, on: task)

        try env.context.saveOrRollback {
            try env.apply(merge, edited: edited, to: task, project: env.project, milestone: milestone)
        }
        #expect(task.milestone?.id == milestone.id)
    }

    @Test func unchangedClosedMilestoneIsPreserved() async throws {
        let env = try TaskEditTestEnv.make()
        let task = try await env.makeTask()
        let milestone = try await makeMilestone(env)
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
        let milestone = try await makeMilestone(env)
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
}

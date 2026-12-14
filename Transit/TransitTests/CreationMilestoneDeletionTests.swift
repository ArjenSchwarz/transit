import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2343 regressions: a milestone deleted by a peer context while task creation
/// is suspended in display-ID allocation must be rejected before insertion. When
/// the live milestone has a pending local edit, the live fetch still returns the
/// stale object, so only the fresh committed view reveals the deletion. Without
/// a pending edit the live fetch already misses; those cases guard that path.
@MainActor @Suite(.serialized)
struct CreationMilestoneDeletionTests {

    private func makeProjectAndMilestone(in context: ModelContext) throws -> (Project, Milestone) {
        let project = Project(name: "Project", description: "", gitRepo: nil, colorHex: "#000000")
        context.insert(project)
        let milestone = Milestone(name: "v1.0", description: nil, project: project, displayID: .permanent(1))
        context.insert(milestone)
        try context.save()
        return (project, milestone)
    }

    private func deleteMilestone(id: UUID, from container: ModelContainer) throws {
        let peer = ModelContext(container)
        let descriptor = FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == id })
        peer.delete(try #require(try peer.fetch(descriptor).first))
        try peer.save()
    }

    private func expectNoTasks(in container: ModelContainer) throws {
        #expect(try ModelContext(container).fetch(FetchDescriptor<TransitTask>()).isEmpty)
    }

    @Test(arguments: [false, true])
    func taskCreationRejectsMilestoneDeletedDuringAllocation(liveMilestoneDirty: Bool) async throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let store = AllocationGatedCounterStore(initialNextDisplayID: 100)
        let service = TaskService(modelContext: context, displayIDAllocator: DisplayIDAllocator(store: store))
        let (project, milestone) = try makeProjectAndMilestone(in: context)
        let milestoneID = milestone.id

        let creation = Task { @MainActor in
            _ = try await service.createTask(
                name: "Must Not Persist", description: nil, type: .bug,
                project: project, milestone: milestone
            )
        }
        let started = await store.waitUntilAllocationStarts()
        #expect(started, "Task creation never reached the allocation suspension")
        guard started else {
            creation.cancel()
            await store.releaseAllocation()
            _ = try? await creation.value
            return
        }
        // A pending local edit keeps the stale object in the live fetch result.
        if liveMilestoneDirty { milestone.name = "Edited Locally" }
        try deleteMilestone(id: milestoneID, from: testContainer.container)
        await store.releaseAllocation()

        do {
            _ = try await creation.value
            Issue.record("Expected milestoneNotOpen, creation succeeded (dirty: \(liveMilestoneDirty))")
        } catch {
            #expect(error as? TaskService.Error == .milestoneNotOpen, "got \(error) (dirty: \(liveMilestoneDirty))")
        }
        #expect(try context.fetch(FetchDescriptor<TransitTask>()).isEmpty)
        try expectNoTasks(in: testContainer.container)
    }

    @Test func addTaskPersistRejectsMilestoneDeletedDuringAllocation() async throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let store = AllocationGatedCounterStore(initialNextDisplayID: 150)
        let service = TaskService(modelContext: context, displayIDAllocator: DisplayIDAllocator(store: store))
        let (project, milestone) = try makeProjectAndMilestone(in: context)
        let milestoneID = milestone.id
        let draft = AddTaskSheet.TaskDraft(
            name: "Must Not Persist", description: nil, type: .feature, priority: .medium,
            projectID: project.id, milestone: milestone
        )

        let persistence = Task { @MainActor in
            try await AddTaskSheet.persist(draft: draft, taskService: service)
        }
        let started = await store.waitUntilAllocationStarts()
        #expect(started, "Add Task never reached the allocation suspension")
        guard started else {
            persistence.cancel()
            await store.releaseAllocation()
            _ = try? await persistence.value
            return
        }
        try deleteMilestone(id: milestoneID, from: testContainer.container)
        await store.releaseAllocation()

        await #expect(throws: TaskService.Error.milestoneNotOpen) {
            try await persistence.value
        }
        try expectNoTasks(in: testContainer.container)
    }

    /// A milestone inserted in the live context but not yet saved is not in the
    /// committed view; it must stay assignable.
    @Test func taskCreationAcceptsPendingUnsavedMilestone() async throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let service = TaskService(
            modelContext: context,
            displayIDAllocator: DisplayIDAllocator(store: InMemoryCounterStore())
        )
        let project = Project(name: "Project", description: "", gitRepo: nil, colorHex: "#000000")
        context.insert(project)
        try context.save()
        let milestone = Milestone(name: "Pending", description: nil, project: project, displayID: .permanent(2))
        context.insert(milestone)

        let task = try await service.createTask(
            name: "Task", description: nil, type: .bug, project: project, milestone: milestone
        )
        #expect(task.milestone?.id == milestone.id)
    }

    /// A milestone deleted in the live context but not yet saved is rejected by
    /// the validator itself, independent of the caller's own guard.
    @Test func validatorRejectsPendingDeletedMilestone() throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let (project, milestone) = try makeProjectAndMilestone(in: context)
        let projectID = project.id
        context.delete(milestone)

        #expect(throws: TaskService.Error.milestoneNotOpen) {
            try TaskCreationMilestoneValidator.validate(milestone, projectID: projectID, in: context)
        }
    }

#if os(macOS)
    @Test func mcpTaskCreationReportsMilestoneDeletedDuringAllocation() async throws {
        let store = AllocationGatedCounterStore(initialNextDisplayID: 300)
        let env = try MCPTestHelpers.makeEnv(taskCounterStore: store)
        let (project, milestone) = try makeProjectAndMilestone(in: env.context)
        let milestoneID = milestone.id

        let request = try MCPTestHelpers.protectedToolCallRequest(
            in: env.context, tool: "create_task",
            arguments: [
                "name": "Must Not Persist", "type": "bug",
                "projectId": project.id.uuidString, "milestone": "v1.0"
            ]
        )
        let creation = Task { @MainActor in await env.handler.handle(request) }
        let started = await store.waitUntilAllocationStarts()
        #expect(started, "MCP task creation never reached the allocation suspension")
        guard started else {
            creation.cancel()
            await store.releaseAllocation()
            _ = await creation.value
            return
        }
        try deleteMilestone(id: milestoneID, from: env.context.container)
        await store.releaseAllocation()

        let response = await creation.value
        #expect(try MCPTestHelpers.isError(response))
        #expect(try MCPTestHelpers.errorCode(response) == "MILESTONE_NOT_OPEN")
        try expectNoTasks(in: env.context.container)
    }
#endif
}

import Foundation
import SwiftData
import Testing
@testable import Transit

@MainActor @Suite(.serialized)
struct TaskServiceStatusCommentFailureTests {

    @Test func saveFailureRollsBackStatusAndDeletesInsertedComment() async throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let service = TaskService(
            modelContext: context,
            displayIDAllocator: DisplayIDAllocator(store: InMemoryCounterStore()),
            statusSave: { _ in throw SaveFailure.simulated }
        )
        let commentService = CommentService(modelContext: context)
        let project = Project(
            name: "Test Project",
            description: "",
            gitRepo: nil,
            colorHex: "#FF0000"
        )
        context.insert(project)
        let task = try await service.createTask(
            name: "Task", description: nil, type: .feature, project: project
        )

        do {
            _ = try service.updateStatus(
                task: task,
                to: .planning,
                comment: "Must not survive",
                commentAuthor: "Agent",
                commentService: commentService
            )
            Issue.record("Expected SaveFailure to be thrown")
        } catch is SaveFailure {
            // Expected
        }

        #expect(task.status == .idea)
        #expect(try commentService.fetchComments(for: task.id).isEmpty)

        // A later unrelated save must not resurrect the failed comment.
        try context.save()
        #expect(try commentService.fetchComments(for: task.id).isEmpty)
    }

    /// T-2360: the comment is rejected after the transition was applied in
    /// memory, so the status change must be discarded with it rather than left
    /// pending for a later save.
    @Test func commentOnPeerDeletedTaskDiscardsStatusChange() async throws {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let service = TaskService(
            modelContext: context,
            displayIDAllocator: DisplayIDAllocator(store: InMemoryCounterStore())
        )
        let commentService = CommentService(modelContext: context)
        let project = Project(name: "Test Project", description: "", gitRepo: nil, colorHex: "#FF0000")
        context.insert(project)
        let task = try await service.createTask(
            name: "Task", description: nil, type: .feature, project: project
        )
        let taskID = task.id

        let peer = ModelContext(testContainer.container)
        let peerTask = try #require(
            try peer.fetch(FetchDescriptor<TransitTask>(predicate: #Predicate { $0.id == taskID })).first
        )
        peer.delete(peerTask)
        try peer.save()

        #expect(throws: CommentService.Error.taskNotFound) {
            try service.updateStatus(
                task: task,
                to: .planning,
                comment: "Must not survive",
                commentAuthor: "Agent",
                commentService: commentService
            )
        }

        #expect(!context.hasChanges)
        let fresh = ModelContext(testContainer.container)
        #expect(try fresh.fetch(FetchDescriptor<TransitTask>()).isEmpty)
        #expect(try fresh.fetch(FetchDescriptor<Transit.Comment>()).isEmpty)
    }
}

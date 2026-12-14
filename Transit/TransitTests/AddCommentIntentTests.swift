import AppIntents
import Foundation
import SwiftData
import Testing
@testable import Transit

@MainActor @Suite(.serialized)
struct AddCommentIntentTests {
    private struct TestServices {
        let task: TaskService
        let comment: CommentService
        let context: ModelContext
    }

    private func makeServices() throws -> TestServices {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let store = InMemoryCounterStore()
        let allocator = DisplayIDAllocator(store: store)
        return TestServices(
            task: TaskService(modelContext: context, displayIDAllocator: allocator),
            comment: CommentService(modelContext: context),
            context: context
        )
    }

    @discardableResult
    private func makeProject(in context: ModelContext) -> Project {
        let project = Project(name: "Test Project", description: "A test project", gitRepo: nil, colorHex: "#FF0000")
        context.insert(project)
        return project
    }

    private func makeTask(svc: TestServices) async throws -> TransitTask {
        let project = makeProject(in: svc.context)
        return try await svc.task.createTask(
            name: "Test Task", description: nil, type: .feature, project: project
        )
    }

    private func intentServices(_ svc: TestServices) -> AddCommentIntent.Services {
        AddCommentIntent.Services(taskService: svc.task, commentService: svc.comment)
    }

    // MARK: - Valid Input

    @Test func performValidInputCreatesComment() async throws {
        let svc = try makeServices()
        let task = try await makeTask(svc: svc)

        try AddCommentIntent.execute(
            taskIdentifier: "\(task.permanentDisplayId!)", // swiftlint:disable:this force_unwrapping
            commentText: "Test comment",
            authorName: "TestBot",
            isAgent: true,
            services: intentServices(svc)
        )

        let comments = try svc.comment.fetchComments(for: task.id)
        #expect(comments.count == 1)
        #expect(comments[0].content == "Test comment")
        #expect(comments[0].authorName == "TestBot")
    }

    // MARK: - Task Not Found

    /// A missing display ID, a missing UUID and an unparseable identifier are all
    /// genuine not-found cases and must keep `TASK_NOT_FOUND` [T-2129].
    @Test(arguments: ["999", "00000000-0000-0000-0000-000000000001", "abc"])
    func performTaskNotFoundThrowsError(identifier: String) async throws {
        let svc = try makeServices()

        #expect {
            try AddCommentIntent.execute(
                taskIdentifier: identifier,
                commentText: "Test comment",
                authorName: "TestBot",
                isAgent: true,
                services: intentServices(svc)
            )
        } throws: { error in
            guard let error = error as? VisualIntentError, case .taskNotFound = error else { return false }
            return error.code == "TASK_NOT_FOUND"
        }
    }

    /// T-2360: a task deleted by a peer context is reported as not found, in the
    /// same shape as a missing identifier, and no comment is saved.
    @Test func performTaskDeletedByPeerContextThrowsTaskNotFound() async throws {
        let svc = try makeServices()
        let task = try await makeTask(svc: svc)
        let taskID = task.id
        let displayID = try #require(task.permanentDisplayId)

        let peer = ModelContext(svc.context.container)
        let peerTask = try #require(
            try peer.fetch(FetchDescriptor<TransitTask>(predicate: #Predicate { $0.id == taskID })).first
        )
        peer.delete(peerTask)
        try peer.save()

        #expect {
            try AddCommentIntent.execute(
                taskIdentifier: "\(displayID)",
                commentText: "Test comment",
                authorName: "TestBot",
                isAgent: true,
                services: intentServices(svc)
            )
        } throws: { error in
            guard let error = error as? VisualIntentError, case .taskNotFound = error else { return false }
            return error.code == "TASK_NOT_FOUND"
        }
        #expect(try ModelContext(svc.context.container).fetch(FetchDescriptor<Transit.Comment>()).isEmpty)
    }

    // MARK: - Empty Content

    @Test func performEmptyContentThrowsError() async throws {
        let svc = try makeServices()
        let task = try await makeTask(svc: svc)

        #expect(throws: VisualIntentError.self) {
            try AddCommentIntent.execute(
                taskIdentifier: "\(task.permanentDisplayId!)", // swiftlint:disable:this force_unwrapping
                commentText: "   ",
                authorName: "TestBot",
                isAgent: true,
                services: intentServices(svc)
            )
        }
    }

    // MARK: - Empty Author Name

    @Test func performEmptyAuthorNameThrowsError() async throws {
        let svc = try makeServices()
        let task = try await makeTask(svc: svc)

        #expect(throws: VisualIntentError.self) {
            try AddCommentIntent.execute(
                taskIdentifier: "\(task.permanentDisplayId!)", // swiftlint:disable:this force_unwrapping
                commentText: "Valid comment",
                authorName: "   ",
                isAgent: true,
                services: intentServices(svc)
            )
        }
    }

    // MARK: - isAgent Defaults

    @Test func performIsAgentTrue() async throws {
        let svc = try makeServices()
        let task = try await makeTask(svc: svc)

        try AddCommentIntent.execute(
            taskIdentifier: "\(task.permanentDisplayId!)", // swiftlint:disable:this force_unwrapping
            commentText: "Agent comment",
            authorName: "TestBot",
            isAgent: true,
            services: intentServices(svc)
        )

        let comments = try svc.comment.fetchComments(for: task.id)
        #expect(comments[0].isAgent == true)
    }

    @Test func performIsAgentFalseWhenToggled() async throws {
        let svc = try makeServices()
        let task = try await makeTask(svc: svc)

        try AddCommentIntent.execute(
            taskIdentifier: "\(task.permanentDisplayId!)", // swiftlint:disable:this force_unwrapping
            commentText: "User comment",
            authorName: "Human",
            isAgent: false,
            services: intentServices(svc)
        )

        let comments = try svc.comment.fetchComments(for: task.id)
        #expect(comments[0].isAgent == false)
    }

    // MARK: - Identifier Formats

    @Test func performAcceptsDisplayIdString() async throws {
        let svc = try makeServices()
        let task = try await makeTask(svc: svc)

        try AddCommentIntent.execute(
            taskIdentifier: "1",
            commentText: "Comment via display ID",
            authorName: "TestBot",
            isAgent: true,
            services: intentServices(svc)
        )

        let comments = try svc.comment.fetchComments(for: task.id)
        #expect(comments.count == 1)
    }

    @Test func performAcceptsUUIDString() async throws {
        let svc = try makeServices()
        let task = try await makeTask(svc: svc)

        try AddCommentIntent.execute(
            taskIdentifier: task.id.uuidString,
            commentText: "Comment via UUID",
            authorName: "TestBot",
            isAgent: true,
            services: intentServices(svc)
        )

        let comments = try svc.comment.fetchComments(for: task.id)
        #expect(comments.count == 1)
    }

    // MARK: - Storage Failure [T-2129]

    private struct FetchFailure: Swift.Error, CustomStringConvertible {
        var description: String { "simulated task lookup fetch failure" }
    }

    private struct FailingFetcher: ModelFetching {
        func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [T] {
            throw FetchFailure()
        }
    }

    @Test(arguments: ["42", "00000000-0000-0000-0000-000000000001"])
    func lookupStorageFailureIsInternalErrorNotTaskNotFound(identifier: String) throws {
        let svc = try makeServices()
        let failingTasks = TaskService(
            modelContext: svc.context,
            displayIDAllocator: DisplayIDAllocator(store: InMemoryCounterStore()),
            fetcher: FailingFetcher()
        )

        do {
            try AddCommentIntent.execute(
                taskIdentifier: identifier,
                commentText: "Hello",
                authorName: "Tester",
                isAgent: false,
                services: .init(taskService: failingTasks, commentService: svc.comment)
            )
            Issue.record("Expected a storage failure")
        } catch let error as VisualIntentError {
            guard case .storageFailure = error else {
                Issue.record("Expected storageFailure, got \(error)")
                return
            }
            #expect(error.code == "INTERNAL_ERROR")
        }
    }
}

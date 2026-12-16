#if os(macOS)
import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2455: a read capture must not leave its private `ModelContext` alive.
///
/// SwiftData never releases a context in which both sides of an inverse
/// relationship were resolved (`project.tasks` and `task.project`, and so on).
/// The capture used to do that on every read, so each MCP read kept one more
/// full copy of the task table in memory for the life of the process.
@MainActor @Suite(.serialized)
struct MCPReadCaptureContextReleaseTests {
    enum Shape: String, CaseIterable, Sendable {
        case oneTaskSummary, oneTaskSummaryWithComments, allTasksSummary, allTasksSummaryWithComments
        case oneTaskFull, oneTaskFullWithComments, allTasksFull, allTasksFullWithComments
        case portfolio, projectCatalog, milestones
        /// Reads by identifier, which load only the matching rows (`MCPReadScopedTaskFetch`).
        case displayIdSummary, displayIdFull, taskIdsFullWithComments

        /// Detail, comments and single-task selection for the task shapes; nil for the others.
        var taskRead: TaskRead? {
            switch self {
            case .oneTaskSummary: TaskRead(detail: .summary, comments: false, oneTask: true)
            case .oneTaskSummaryWithComments: TaskRead(detail: .summary, comments: true, oneTask: true)
            case .allTasksSummary: TaskRead(detail: .summary, comments: false, oneTask: false)
            case .allTasksSummaryWithComments: TaskRead(detail: .summary, comments: true, oneTask: false)
            case .oneTaskFull: TaskRead(detail: .fullRecord, comments: false, oneTask: true)
            case .oneTaskFullWithComments: TaskRead(detail: .fullRecord, comments: true, oneTask: true)
            case .allTasksFull: TaskRead(detail: .fullRecord, comments: false, oneTask: false)
            case .allTasksFullWithComments: TaskRead(detail: .fullRecord, comments: true, oneTask: false)
            default: nil
            }
        }
    }

    struct TaskRead {
        var detail: ReadTaskCaptureDetail = .summary
        var comments = false
        var oneTask = false
    }

    /// Deletes the fixture's store directory when the fixture goes away.
    final class StoreDirectory {
        let url: URL
        init() throws {
            url = FileManager.default.temporaryDirectory
                .appendingPathComponent("T2455ContextRelease-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    final class WeakContext {
        weak var value: ModelContext?
        init(_ value: ModelContext) { self.value = value }
    }

    /// Weak references to every context a capture handed to its fetch hooks.
    final class SeenContexts {
        private var contexts: [WeakContext] = []
        func record(_ context: ModelContext) { contexts.append(WeakContext(context)) }
        var recorded: Int { contexts.count }
        var alive: Int { contexts.filter { $0.value != nil }.count }
    }

    struct Store {
        let directory: StoreDirectory
        let owner: TestModelContainer
        let projects: [Project]
        let milestones: [Milestone]
        let tasks: [TransitTask]
    }

    @Test(arguments: Shape.allCases)
    func captureReleasesItsContext(shape: Shape) async throws {
        let store = try makeStore()
        let seen = SeenContexts()
        let source = builder(store, seen: seen)
        for _ in 0..<2 { _ = try source.capture(request(shape, store: store)) }
        #expect(seen.recorded > 0, "the fetch hooks never saw the capture's context")
        #expect(try await aliveAfterSettling(seen) == 0, "capture left its ModelContext alive")
    }

    /// The membership lists must describe the same saved relationships whether
    /// they come from the fetched rows or from the to-many side.
    @Test func capturedMembershipMatchesTheSavedRelationships() throws {
        let store = try makeStore()
        let view = try MCPReadCaptureBuilder(container: store.owner.container)
            .capture(request(.portfolio, store: store))
        for project in store.projects {
            let captured = try #require(view.projects.first { $0.id == project.id })
            #expect(Set(captured.taskKeys) == (try keys(project.tasks ?? [])))
            #expect(captured.taskKeys.count == (project.tasks ?? []).count)
            #expect(Set(captured.milestoneKeys) == (try keys(project.milestones ?? [])))
            #expect(captured.milestoneKeys.count == (project.milestones ?? []).count)
        }
        try expectMilestoneMembership(view, store: store)
    }

    /// A milestone read fetches no tasks, so its task lists still come from the to-many side.
    @Test func milestoneReadKeepsTaskMembershipWithoutFetchingTasks() throws {
        let store = try makeStore()
        let view = try MCPReadCaptureBuilder(container: store.owner.container)
            .capture(request(.milestones, store: store))
        try expectMilestoneMembership(view, store: store)
    }

    private func expectMilestoneMembership(_ view: CapturedReadView, store: Store) throws {
        for milestone in store.milestones {
            let captured = try #require(view.milestones.first { $0.id == milestone.id })
            let expected = milestone.tasks ?? []
            #expect(Set(captured.taskKeys) == (try keys(expected)))
            #expect(captured.taskKeys.count == expected.count)
            let record = try #require(
                try JSONSerialization.jsonObject(with: captured.selectedRecordJSON) as? [String: Any])
            #expect(record["taskCount"] as? Int == expected.count)
        }
    }

    // MARK: - Fixture

    /// Three projects (one empty), four milestones (one without tasks) and
    /// tasks with and without a milestone, saved to an on-disk store.
    private func makeStore() throws -> Store {
        let directory = try StoreDirectory()
        let schema = try TestModelContainer().container.schema
        let configuration = ModelConfiguration(schema: schema, url: directory.url.appendingPathComponent("read.store"),
                                               cloudKitDatabase: .none)
        let owner = try TestModelContainer(schema: schema, configurations: [configuration])
        let context = owner.context
        let projects = (0..<3).map { Project(name: "P\($0)", description: "", gitRepo: nil, colorHex: "#123456") }
        projects.forEach(context.insert)
        let milestones = (0..<4).map {
            Milestone(name: "M\($0)", description: nil, project: projects[$0 % 2], displayID: .permanent($0 + 1))
        }
        milestones.forEach(context.insert)
        var tasks: [TransitTask] = []
        for index in 0..<60 {
            let project = projects[index % 2]
            let task = TransitTask(name: "Task \(index)", description: "description \(index)", type: .bug,
                                   project: project, displayID: .permanent(index + 1))
            context.insert(task)
            // The last milestone stays empty; milestones only take tasks from their own project.
            if index % 3 == 0 { task.milestone = milestones[index % 2] }
            if index % 4 == 0 {
                context.insert(Transit.Comment(content: "comment \(index)", authorName: "fixture", isAgent: true,
                                               task: task))
            }
            tasks.append(task)
        }
        context.insert(TaskLinkOccurrence(id: UUID(), kindRawValue: "dependency", sourceTaskID: tasks[0].id,
                                          targetTaskID: tasks[1].id, createdAt: Date()))
        try context.save()
        return Store(directory: directory, owner: owner, projects: projects, milestones: milestones, tasks: tasks)
    }

    private func builder(_ store: Store, seen: SeenContexts) -> MCPReadCaptureBuilder {
        MCPReadCaptureBuilder(container: store.owner.container, fetchTasks: { context in
            seen.record(context)
            return try context.fetch(FetchDescriptor<TransitTask>())
        }, fetchMilestones: { context in
            seen.record(context)
            return try context.fetch(FetchDescriptor<Milestone>())
        })
    }

    private func request(_ shape: Shape, store: Store) -> ReadCaptureRequest {
        switch shape {
        case .portfolio:
            return ReadCaptureRequest(projectSelectors: nil, selection: .portfolio,
                                      completeness: .completePortfolio, includeComments: false)
        case .projectCatalog:
            return ReadCaptureRequest(projectSelectors: nil, selection: .projectCatalog,
                                      completeness: .selectedRead, includeComments: false)
        case .milestones:
            return ReadCaptureRequest(projectSelectors: nil, selection: .milestones,
                                      completeness: .selectedRead, includeComments: false)
        case .displayIdSummary: return identifierRequest(["displayId": 1], detail: "summary", comments: false)
        case .displayIdFull: return identifierRequest(["displayId": 1], detail: "full", comments: false)
        case .taskIdsFullWithComments:
            return identifierRequest(["taskIds": [store.tasks[0].id.uuidString, store.tasks[3].id.uuidString]],
                                     detail: "full", comments: true)
        default:
            return taskRequest(shape, selectedTaskID: store.tasks[0].id)
        }
    }

    /// The request `MCPReadService` builds for a `query_tasks` call by identifier.
    private func identifierRequest(_ selector: [String: Any], detail: String, comments: Bool) -> ReadCaptureRequest {
        let args = selector.merging(["detailLevel": detail, "includeComments": comments, "limit": 10]) { first, _ in
            first
        }
        let query = try? MCPTaskQueryRequest.parse(args)
        return MCPReadService.captureRequest(
            tool: "query_tasks", arguments: args, selection: .tasks(detail: detail == "full" ? .fullRecord : .summary),
            includeComments: comments, query: query)
    }

    private func taskRequest(_ shape: Shape, selectedTaskID id: UUID) -> ReadCaptureRequest {
        let read = shape.taskRead ?? TaskRead()
        let one: @MainActor @Sendable ([ReadTaskSelectionValue]) throws -> Set<LocalRecordKey> = { values in
            Set(values.filter { $0.id == id }.map(\.physicalKey))
        }
        return ReadCaptureRequest(projectSelectors: nil, selection: .tasks(detail: read.detail),
                                  completeness: .selectedRead, includeComments: read.comments,
                                  selectTaskBodies: read.oneTask ? one : nil)
    }

    /// A released context goes away as soon as the capture returns; the short
    /// wait only keeps a slow machine from reporting a false leak.
    private func aliveAfterSettling(_ seen: SeenContexts) async throws -> Int {
        for _ in 0..<40 where seen.alive > 0 { try await Task.sleep(for: .milliseconds(50)) }
        return seen.alive
    }

    private func keys(_ models: [some PersistentModel]) throws -> Set<LocalRecordKey> {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Set(try models.map { LocalRecordKey(encodedIdentifier: try encoder.encode($0.persistentModelID)) })
    }
}
#endif

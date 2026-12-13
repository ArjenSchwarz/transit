import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-1769: a storage read failure while validating a loser must be reported as
/// `fetch-failed`, never as `stale-id`, and must not cause any write.
@MainActor
@Suite(.serialized)
struct DisplayIDMaintenanceFetchFailureTests {

    private struct ReadFailure: Error, LocalizedError {
        var errorDescription: String? { "disk unavailable" }
    }

    /// Passes reads through to `context`, throwing on the call numbers in `failingCalls`.
    private final class FlakyFetcher: ModelFetching {
        private let context: ModelContext
        private let failingCalls: Set<Int>
        private var calls = 0

        init(context: ModelContext, failingCalls: Set<Int>) {
            self.context = context
            self.failingCalls = failingCalls
        }

        func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [T] {
            calls += 1
            if failingCalls.contains(calls) { throw ReadFailure() }
            return try context.fetch(descriptor)
        }
    }

    private struct Env {
        let context: ModelContext
        let service: DisplayIDMaintenanceService
        let taskStore: InMemoryCounterStore
        let milestoneStore: InMemoryCounterStore
        let loserId: UUID
    }

    private enum Kind { case task, milestone }
    private enum Failing { case live, probe(call: Int) }

    private func makeEnv(_ kind: Kind, failing: Failing) throws -> Env {
        let container = try TestModelContainer()
        let context = container.context
        let project = Project(name: "P", description: "", gitRepo: nil, colorHex: "#FF0000")
        context.insert(project)
        let loserId = UUID()
        for index in 0..<2 {
            let date = Date(timeIntervalSince1970: Double(1000 * (index + 1)))
            let id = index == 1 ? loserId : UUID()
            switch kind {
            case .task:
                let task = TransitTask(name: "T\(index)", type: .feature, project: project, displayID: .permanent(5))
                task.id = id
                task.creationDate = date
                context.insert(task)
            case .milestone:
                let milestone = Milestone(name: "M\(index)", project: project, displayID: .permanent(5))
                milestone.id = id
                milestone.creationDate = date
                context.insert(milestone)
            }
        }
        try context.save()

        let lookup: DisplayIDRecordLookup
        switch failing {
        case .live:
            lookup = DisplayIDRecordLookup(
                modelContext: context,
                liveFetcher: FlakyFetcher(context: context, failingCalls: [1])
            )
        case .probe(let call):
            lookup = DisplayIDRecordLookup(
                modelContext: context,
                probeFetcher: FlakyFetcher(context: ModelContext(context.container), failingCalls: [call])
            )
        }
        let taskStore = InMemoryCounterStore(initialNextDisplayID: 1)
        let milestoneStore = InMemoryCounterStore(initialNextDisplayID: 1)
        let service = DisplayIDMaintenanceService(
            modelContext: context,
            taskAllocator: DisplayIDAllocator(store: taskStore),
            milestoneAllocator: DisplayIDAllocator(store: milestoneStore),
            commentService: CommentService(modelContext: context),
            lookup: lookup
        )
        return Env(
            context: context, service: service,
            taskStore: taskStore, milestoneStore: milestoneStore, loserId: loserId
        )
    }

    private func assertFetchFailedWithoutWrite(
        _ env: Env, _ kind: Kind
    ) async throws {
        let result = await env.service.reassignDuplicates()
        let group = try #require(result.groups.first)
        #expect(group.failure?.code == .fetchFailed)
        #expect(group.failure?.message.contains("disk unavailable") == true)
        #expect(group.reassignments.isEmpty)

        // The loser keeps its scanned ID and (for tasks) gets no audit comment.
        let probe = ModelContext(env.context.container)
        let id = env.loserId
        switch kind {
        case .task:
            let task = try #require(try probe.fetch(FetchDescriptor<TransitTask>(
                predicate: #Predicate { $0.id == id })).first)
            #expect(task.permanentDisplayId == 5)
            #expect(try probe.fetch(FetchDescriptor<Transit.Comment>()).isEmpty)
        case .milestone:
            let milestone = try #require(try probe.fetch(FetchDescriptor<Milestone>(
                predicate: #Predicate { $0.id == id })).first)
            #expect(milestone.permanentDisplayId == 5)
        }
    }

    @Test func taskLiveFetchFailureIsFetchFailed() async throws {
        let env = try makeEnv(.task, failing: .live)
        try await assertFetchFailedWithoutWrite(env, .task)
    }

    @Test func taskCommittedProbeFailureIsFetchFailed() async throws {
        let env = try makeEnv(.task, failing: .probe(call: 1))
        try await assertFetchFailedWithoutWrite(env, .task)
    }

    @Test func taskPostAllocationProbeFailureIsFetchFailedWithoutWrite() async throws {
        let env = try makeEnv(.task, failing: .probe(call: 2))
        try await assertFetchFailedWithoutWrite(env, .task)
    }

    @Test func milestoneLiveFetchFailureIsFetchFailed() async throws {
        let env = try makeEnv(.milestone, failing: .live)
        try await assertFetchFailedWithoutWrite(env, .milestone)
    }

    @Test func milestoneCommittedProbeFailureIsFetchFailed() async throws {
        let env = try makeEnv(.milestone, failing: .probe(call: 1))
        try await assertFetchFailedWithoutWrite(env, .milestone)
    }

    @Test func milestonePostAllocationProbeFailureIsFetchFailedWithoutWrite() async throws {
        let env = try makeEnv(.milestone, failing: .probe(call: 2))
        try await assertFetchFailedWithoutWrite(env, .milestone)
    }

    @Test func fetchFailedRawValue() {
        #expect(FailureCode.fetchFailed.rawValue == "fetch-failed")
    }
}

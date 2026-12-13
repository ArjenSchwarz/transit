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
        /// Owns the in-memory store for the lifetime of the test.
        let testContainer: TestModelContainer
        let context: ModelContext
        let service: DisplayIDMaintenanceService
        let taskStore: InMemoryCounterStore
        let milestoneStore: InMemoryCounterStore
        /// Records sharing display ID 5, oldest first: index 0 wins, the rest are losers.
        let recordIds: [UUID]
    }

    private enum Kind { case task, milestone }
    private enum Failing { case live(call: Int), probe(call: Int) }

    private func makeEnv(_ kind: Kind, failing: Failing, records: Int = 2) throws -> Env {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let project = Project(name: "P", description: "", gitRepo: nil, colorHex: "#FF0000")
        context.insert(project)
        let recordIds = (0..<records).map { _ in UUID() }
        for (index, id) in recordIds.enumerated() {
            let date = Date(timeIntervalSince1970: Double(1000 * (index + 1)))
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
        case .live(let call):
            lookup = DisplayIDRecordLookup(
                modelContext: context,
                liveFetcher: FlakyFetcher(context: context, failingCalls: [call])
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
            testContainer: testContainer, context: context, service: service,
            taskStore: taskStore, milestoneStore: milestoneStore, recordIds: recordIds
        )
    }

    /// Reads the committed display ID through a fresh context.
    private func storedDisplayId(_ env: Env, _ kind: Kind, id: UUID) throws -> Int? {
        let probe = ModelContext(env.context.container)
        switch kind {
        case .task:
            return try #require(try probe.fetch(FetchDescriptor<TransitTask>(
                predicate: #Predicate { $0.id == id })).first).permanentDisplayId
        case .milestone:
            return try #require(try probe.fetch(FetchDescriptor<Milestone>(
                predicate: #Predicate { $0.id == id })).first).permanentDisplayId
        }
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
        #expect(try storedDisplayId(env, kind, id: env.recordIds[1]) == 5)
        if case .task = kind {
            let probe = ModelContext(env.context.container)
            #expect(try probe.fetch(FetchDescriptor<Transit.Comment>()).isEmpty)
        }
    }

    /// The second loser's read fails: the first loser's reassignment is kept and
    /// reported, and the loop stops before the third loser.
    private func assertLaterFailureKeepsEarlierReassignment(_ kind: Kind) async throws {
        let env = try makeEnv(kind, failing: .live(call: 2), records: 4)
        let result = await env.service.reassignDuplicates()
        let group = try #require(result.groups.first)
        #expect(group.failure?.code == .fetchFailed)
        #expect(group.reassignments.map(\.id) == [env.recordIds[1]])

        let newId = try #require(group.reassignments.first?.newDisplayId)
        #expect(newId != 5)
        #expect(try storedDisplayId(env, kind, id: env.recordIds[1]) == newId)
        #expect(try storedDisplayId(env, kind, id: env.recordIds[2]) == 5)
        #expect(try storedDisplayId(env, kind, id: env.recordIds[3]) == 5)
    }

    @Test func taskLiveFetchFailureIsFetchFailed() async throws {
        let env = try makeEnv(.task, failing: .live(call: 1))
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
        let env = try makeEnv(.milestone, failing: .live(call: 1))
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

    @Test func taskLaterLoserFetchFailureKeepsEarlierReassignment() async throws {
        try await assertLaterFailureKeepsEarlierReassignment(.task)
    }

    @Test func milestoneLaterLoserFetchFailureKeepsEarlierReassignment() async throws {
        try await assertLaterFailureKeepsEarlierReassignment(.milestone)
    }

    @Test func fetchFailedRawValue() {
        #expect(FailureCode.fetchFailed.rawValue == "fetch-failed")
    }
}

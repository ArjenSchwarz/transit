import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2069: name-addressed milestone task filters must fail closed when one project
/// holds more than one normalized-equal milestone (CloudKit sync can import such
/// records), while identically named milestones in different projects still
/// aggregate (T-292).
@MainActor @Suite(.serialized)
struct TaskQueryAmbiguousMilestoneNameTests {

    private struct Fixture {
        let context: ModelContext
        let alpha: Project
        let beta: Project
    }

    private func makeFixture(
        _ context: ModelContext, duplicateInAlpha: Bool, betaHasMilestone: Bool
    ) throws -> Fixture {
        let alpha = Project(name: "Alpha", description: "", gitRepo: nil, colorHex: "#FF0000")
        let beta = Project(name: "Beta Project", description: "", gitRepo: nil, colorHex: "#00FF00")
        context.insert(alpha)
        context.insert(beta)
        var displayID = 1
        func add(_ name: String, in project: Project) {
            let milestone = Milestone(name: name, description: nil, project: project, displayID: .permanent(displayID))
            context.insert(milestone)
            let task = TransitTask(
                name: "Task \(displayID)", type: .feature, project: project, displayID: .permanent(100 + displayID)
            )
            StatusEngine.initializeNewTask(task)
            task.milestone = milestone
            context.insert(task)
            displayID += 1
        }
        add("Beta", in: alpha)
        if duplicateInAlpha { add("beta", in: alpha) }
        if betaHasMilestone { add("BETA", in: beta) }
        try context.save()
        return Fixture(context: context, alpha: alpha, beta: beta)
    }

    // MARK: App Intent

    private func runIntent(_ fixture: Fixture, input: String) -> String {
        let context = fixture.context
        let allocator = DisplayIDAllocator(store: InMemoryCounterStore())
        return QueryTasksIntent.execute(
            input: input,
            projectService: ProjectService(modelContext: context),
            taskService: TaskService(modelContext: context, displayIDAllocator: allocator),
            milestoneService: MilestoneService(modelContext: context, displayIDAllocator: allocator)
        )
    }

    private func intentError(_ response: String) throws -> String? {
        let data = try #require(response.data(using: .utf8))
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
    }

    private func intentCount(_ response: String) throws -> Int {
        let data = try #require(response.data(using: .utf8))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]]).count
    }

    @Test func intentRejectsSameProjectDuplicateName() throws {
        let container = try TestModelContainer()
        let fixture = try makeFixture(container.context, duplicateInAlpha: true, betaHasMilestone: false)
        let unscoped = runIntent(fixture, input: #"{"milestone":"BETA"}"#)
        #expect(try intentError(unscoped) == "AMBIGUOUS_MILESTONE")
        let scoped = runIntent(fixture, input: #"{"milestone":"beta","projectId":"\#(fixture.alpha.id.uuidString)"}"#)
        #expect(try intentError(scoped) == "AMBIGUOUS_MILESTONE")
    }

    @Test func intentStillAggregatesAcrossProjects() throws {
        let container = try TestModelContainer()
        let fixture = try makeFixture(container.context, duplicateInAlpha: false, betaHasMilestone: true)
        #expect(try intentCount(runIntent(fixture, input: #"{"milestone":"beta"}"#)) == 2)
        let scoped = runIntent(fixture, input: #"{"milestone":"beta","projectId":"\#(fixture.beta.id.uuidString)"}"#)
        #expect(try intentCount(scoped) == 1)
    }

    @Test func projectlessMilestonesAreNotSameProjectDuplicates() {
        let project = UUID()
        #expect(MilestoneNamePolicy.hasSameProjectDuplicate([project, project]))
        #expect(MilestoneNamePolicy.hasSameProjectDuplicate([nil, nil]) == false)
        #expect(MilestoneNamePolicy.hasSameProjectDuplicate([project, nil, UUID()]) == false)
    }

    @Test func intentAggregatesProjectlessSameNameMilestones() throws {
        let container = try TestModelContainer()
        let fixture = try makeFixture(container.context, duplicateInAlpha: true, betaHasMilestone: false)
        for milestone in try fixture.context.fetch(FetchDescriptor<Milestone>()) {
            milestone.project = nil
        }
        try fixture.context.save()
        #expect(try intentCount(runIntent(fixture, input: #"{"milestone":"beta"}"#)) == 2)
    }

    @Test func intentReportsInvalidProjectIdBeforeAmbiguity() throws {
        let container = try TestModelContainer()
        let fixture = try makeFixture(container.context, duplicateInAlpha: true, betaHasMilestone: false)
        let response = runIntent(fixture, input: #"{"milestone":"beta","projectId":"not-a-uuid"}"#)
        #expect(try intentError(response) == "INVALID_INPUT")
    }

    @Test func intentMilestoneDisplayIdSkipsNameAmbiguityCheck() throws {
        let container = try TestModelContainer()
        let fixture = try makeFixture(container.context, duplicateInAlpha: true, betaHasMilestone: false)
        let response = runIntent(fixture, input: #"{"milestoneDisplayId":1,"milestone":"beta"}"#)
        #expect(try intentCount(response) == 1)
    }

    // MARK: MCP

    #if os(macOS)
    private func queryMCP(_ arguments: [String: Any], duplicateInAlpha: Bool) async throws -> JSONRPCResponse? {
        let env = try MCPTestHelpers.makeEnv()
        _ = try makeFixture(env.context, duplicateInAlpha: duplicateInAlpha, betaHasMilestone: true)
        return await env.handler.handle(MCPTestHelpers.toolCallRequest(
            tool: "query_tasks",
            arguments: arguments.merging(
                ["detailLevel": "summary", "includeComments": false, "limit": 100]
            ) { _, new in new }
        ))
    }

    @Test func mcpUnscopedRejectsSameProjectDuplicateName() async throws {
        let response = try await queryMCP(["milestone": "BETA"], duplicateInAlpha: true)
        #expect(try MCPTestHelpers.isError(response))
        #expect(try MCPTestHelpers.queryErrorMessage(response).contains("Multiple milestones named"))
    }

    @Test func mcpScopedRejectsSameProjectDuplicateName() async throws {
        let response = try await queryMCP(["milestone": "beta", "project": "Alpha"], duplicateInAlpha: true)
        #expect(try MCPTestHelpers.isError(response))
        #expect(try MCPTestHelpers.queryErrorMessage(response).contains("Multiple milestones named"))
    }

    @Test func mcpUnscopedStillAggregatesAcrossProjects() async throws {
        let response = try await queryMCP(["milestone": "beta"], duplicateInAlpha: false)
        #expect(try MCPTestHelpers.isError(response) == false)
        #expect(try MCPTestHelpers.decodeQueryResults(response).count == 2)
    }
    #endif
}

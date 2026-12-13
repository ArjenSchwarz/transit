#if os(macOS)
import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2077: a present non-string `project` filter must be rejected on every milestone query
/// surface even when a valid `projectId` takes identifier precedence, for both the full
/// query and the displayId query.
@MainActor @Suite(.serialized)
struct MilestoneProjectFilterShapeTests {

    @MainActor private final class Source: MCPReadCaptureSource {
        let builder: MCPReadCaptureBuilder
        init(_ fixture: TestModelContainer) {
            builder = MCPReadCaptureBuilder(container: fixture.container, fence: .actorOnlyTestFixture)
        }
        func capture(_ request: ReadCaptureRequest) throws -> CapturedReadView {
            try builder.capture(request)
        }
    }

    private func arguments(projectId: UUID, displayId: Int?) -> [String: Any] {
        var args: [String: Any] = ["projectId": projectId.uuidString, "project": 42]
        if let displayId { args["displayId"] = displayId }
        return args
    }

    private static func isProjectShapeError(_ error: any Error) -> Bool {
        guard let error = error as? MCPTaskQueryError else { return false }
        return error.code == "INVALID_INPUT" && error.message == "project must be a string"
    }

    @Test func legacyMCPHandlerRejectsNonStringProjectWithProjectId() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let project = MCPTestHelpers.makeProject(in: env.context)
        let milestone = try await env.milestoneService.createMilestone(
            name: "Release", description: nil, project: project)
        for displayId in [Int?.none, milestone.permanentDisplayId] {
            let response = await env.handler.handle(MCPTestHelpers.toolCallRequest(
                tool: "query_milestones", arguments: arguments(projectId: project.id, displayId: displayId)))
            #expect(try MCPTestHelpers.isError(response))
            #expect(try MCPTestHelpers.errorText(response) == "project must be a string")
        }
    }

    @Test func intentRejectsNonStringProjectWithProjectId() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let project = MCPTestHelpers.makeProject(in: env.context)
        let milestone = try await env.milestoneService.createMilestone(
            name: "Release", description: nil, project: project)
        for displayId in [Int?.none, milestone.permanentDisplayId] {
            let data = try JSONSerialization.data(
                withJSONObject: arguments(projectId: project.id, displayId: displayId))
            let response = QueryMilestonesIntent.execute(
                input: try #require(String(data: data, encoding: .utf8)),
                milestoneService: env.milestoneService, projectService: env.projectService)
            let parsed = try #require(try JSONSerialization.jsonObject(
                with: Data(response.utf8)) as? [String: Any])
            #expect(parsed["error"] as? String == "INVALID_INPUT")
            #expect(parsed["hint"] as? String == "project must be a string")
        }
    }

    @Test func capturedReadRejectsNonStringProjectWithProjectId() async throws {
        let fixture = try TestModelContainer()
        let project = Project(name: "P", description: "", gitRepo: nil, colorHex: "blue")
        fixture.context.insert(project)
        fixture.context.insert(Milestone(name: "Release", project: project, displayID: .permanent(7)))
        try fixture.context.save()
        let source = Source(fixture)
        let service = MCPReadService(source: source, monitor: MCPImportEvidenceMonitor(
            syncActive: false, storeIdentifier: nil), snapshots: MCPTaskQuerySnapshotStore())

        for displayId in [Int?.none, 7] {
            let args = arguments(projectId: project.id, displayId: displayId)
            // Production validation hook (runs before any milestone fetch). The selection
            // mirrors MCPReadService, which captures tasks for a displayId milestone query.
            let request = service.captureRequest(tool: "query_milestones", arguments: args,
                selection: displayId == nil ? .milestones : .tasks(detail: .summary),
                includeComments: false, query: nil)
            #expect { try source.capture(request) } throws: { Self.isProjectShapeError($0) }
            // Projection entry point.
            let view = try source.capture(service.captureRequest(
                tool: "query_milestones", arguments: ["projectId": project.id.uuidString],
                selection: .milestones, includeComments: false, query: nil))
            #expect {
                try MCPReadProjection.milestones(view, arguments: args)
            } throws: { Self.isProjectShapeError($0) }
        }
    }
}
#endif

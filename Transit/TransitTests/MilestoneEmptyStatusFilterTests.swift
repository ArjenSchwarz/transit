#if os(macOS)
import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2178: `query_milestones` must treat `status: []` as absent (like `query_tasks`), alone and
/// combined with displayId, project and search filters, on both the legacy handler and the
/// captured read projection.
@MainActor @Suite(.serialized)
struct MilestoneEmptyStatusFilterTests {

    private static let combinations: [[String: Any]] = [
        [:], ["displayId": 1], ["project": "Alpha"], ["search": "Release"],
        ["displayId": 1, "project": "Alpha", "search": "Release"]
    ]

    @MainActor private final class Source: MCPReadCaptureSource {
        let builder: MCPReadCaptureBuilder
        init(_ fixture: TestModelContainer) {
            builder = MCPReadCaptureBuilder(container: fixture.container, fence: .actorOnlyTestFixture)
        }
        func capture(_ request: ReadCaptureRequest) throws -> CapturedReadView {
            try builder.capture(request)
        }
    }

    private func names(_ results: [[String: Any]]) -> [String] {
        results.compactMap { $0["name"] as? String }.sorted()
    }

    @Test func legacyHandlerTreatsEmptyStatusAsAbsent() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let alpha = MCPTestHelpers.makeProject(in: env.context, name: "Alpha")
        let beta = MCPTestHelpers.makeProject(in: env.context, name: "Beta")
        _ = try await env.milestoneService.createMilestone(name: "Release 1", description: nil, project: alpha)
        _ = try await env.milestoneService.createMilestone(name: "Release 2", description: nil, project: beta)
        for base in Self.combinations {
            var withEmpty = base
            withEmpty["status"] = [String]()
            let absent = try MCPTestHelpers.decodeArrayResult(await env.handler.handle(
                MCPTestHelpers.toolCallRequest(tool: "query_milestones", arguments: base)))
            let empty = try MCPTestHelpers.decodeArrayResult(await env.handler.handle(
                MCPTestHelpers.toolCallRequest(tool: "query_milestones", arguments: withEmpty)))
            #expect(!absent.isEmpty)
            #expect(names(empty) == names(absent), "arguments \(base)")
        }
    }

    @Test func capturedReadTreatsEmptyStatusAsAbsent() throws {
        let fixture = try TestModelContainer()
        let alpha = Project(name: "Alpha", description: "", gitRepo: nil, colorHex: "blue")
        let beta = Project(name: "Beta", description: "", gitRepo: nil, colorHex: "blue")
        fixture.context.insert(alpha)
        fixture.context.insert(beta)
        fixture.context.insert(Milestone(name: "Release 1", project: alpha, displayID: .permanent(1)))
        let done = Milestone(name: "Release 2", project: beta, displayID: .permanent(2))
        done.status = .done
        fixture.context.insert(done)
        try fixture.context.save()
        let source = Source(fixture)
        let service = MCPReadService(source: source, monitor: MCPImportEvidenceMonitor(
            syncActive: false, storeIdentifier: nil), snapshots: MCPTaskQuerySnapshotStore())
        func run(_ args: [String: Any]) throws -> [String] {
            let request = service.captureRequest(tool: "query_milestones", arguments: args,
                selection: .milestones, includeComments: false, query: nil)
            return names(try MCPReadProjection.milestones(try source.capture(request), arguments: args))
        }
        for base in Self.combinations {
            var withEmpty = base
            withEmpty["status"] = [String]()
            let absent = try run(base)
            #expect(!absent.isEmpty)
            #expect(try run(withEmpty) == absent, "arguments \(base)")
        }
        // A non-empty status array must still filter: the fix only relaxes the empty case.
        #expect(try run(["status": ["done"]]) == ["Release 2"])
    }
}
#endif

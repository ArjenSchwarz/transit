#if os(macOS)
import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2083: a whitespace-only required name must come back as a field-specific
/// INVALID_INPUT error (not an internal-looking failure) and create nothing.
@MainActor @Suite(.serialized)
struct MCPWhitespaceNameTests {

    private func errorCode(_ response: JSONRPCResponse?) throws -> String {
        let error = try #require(MCPTestHelpers.decodeResult(response)["error"] as? [String: Any])
        return try #require(error["code"] as? String)
    }

    @Test func createTaskWhitespaceNameIsInvalidInput() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let project = MCPTestHelpers.makeProject(in: env.context)

        let response = await env.handler.handle(try MCPTestHelpers.protectedToolCallRequest(
            in: env.context, tool: "create_task",
            arguments: ["name": "   ", "type": "bug", "projectId": project.id.uuidString]
        ))

        #expect(try MCPTestHelpers.isError(response))
        #expect(try errorCode(response) == "INVALID_INPUT")
        #expect(try MCPTestHelpers.errorText(response) == "Task name cannot be empty.")
        #expect(try env.context.fetch(FetchDescriptor<TransitTask>()).isEmpty)
    }

    @Test func createMilestoneWhitespaceNameIsInvalidInput() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let project = MCPTestHelpers.makeProject(in: env.context)

        let response = await env.handler.handle(try MCPTestHelpers.protectedToolCallRequest(
            in: env.context, tool: "create_milestone",
            arguments: ["name": "   ", "projectId": project.id.uuidString]
        ))

        #expect(try MCPTestHelpers.isError(response))
        #expect(try errorCode(response) == "INVALID_INPUT")
        #expect(try MCPTestHelpers.errorText(response) == "Milestone name cannot be empty")
        #expect(try env.context.fetch(FetchDescriptor<Milestone>()).isEmpty)
    }

    @Test func createProjectWhitespaceNameIsInvalidInput() async throws {
        let env = try MCPTestHelpers.makeEnv()

        let response = await env.handler.handle(try MCPTestHelpers.protectedToolCallRequest(
            in: env.context, tool: "create_project",
            arguments: ["name": "   ", "colorHex": "FF0000"]
        ))

        #expect(try MCPTestHelpers.isError(response))
        #expect(try errorCode(response) == "INVALID_INPUT")
        #expect(try MCPTestHelpers.errorText(response) == "Project name must not be empty or whitespace-only")
        #expect(try env.context.fetch(FetchDescriptor<Project>()).isEmpty)
    }

    /// `updateName_rejectsWhitespaceOnly` only asserts isError, so this pins the code too.
    @Test func updateTaskWhitespaceNameIsInvalidInput() async throws {
        let env = try MCPTestHelpers.makeEnv()
        let project = MCPTestHelpers.makeProject(in: env.context)
        let task = try await env.taskService.createTask(
            name: "Original", description: nil, type: .feature, project: project)
        let displayId = try #require(task.permanentDisplayId)

        let response = await env.handler.handle(try MCPTestHelpers.protectedToolCallRequest(
            in: env.context, tool: "update_task",
            arguments: ["displayId": displayId, "name": "   "]
        ))

        #expect(try MCPTestHelpers.isError(response))
        #expect(try errorCode(response) == "INVALID_INPUT")
        #expect(try MCPTestHelpers.errorText(response) == "Task name cannot be empty")
        #expect(task.name == "Original")
    }
}
#endif

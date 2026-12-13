import Foundation
import SwiftData
import Testing
@testable import Transit

@MainActor @Suite(.serialized)
struct TaskDetailResolutionTests {
    private struct FetchFailure: Swift.Error {}

    private func makeTask() throws -> (TransitTask, TestModelContainer) {
        let fixture = try TestModelContainer()
        let project = Project(name: "P", description: "", gitRepo: nil, colorHex: "#FF0000")
        fixture.context.insert(project)
        let task = TransitTask(name: "t", type: .feature, project: project, displayID: .permanent(1))
        fixture.context.insert(task)
        return (task, fixture)
    }

    @Test func foundTaskIsReturned() throws {
        let (task, _) = try makeTask()
        let result = TaskDetailResolution.resolve(task.id) { _ in task }
        guard case .found(let resolved) = result else {
            Issue.record("expected .found, got \(result)")
            return
        }
        #expect(resolved === task)
    }

    @Test func successfulEmptyFetchIsNotFound() {
        let result = TaskDetailResolution.resolve(UUID()) { _ in nil }
        guard case .notFound = result else {
            Issue.record("expected .notFound, got \(result)")
            return
        }
    }

    /// T-2202: a throwing fetch must not be reported as a missing task.
    @Test func throwingFetchIsFailedNotNotFound() {
        let result = TaskDetailResolution.resolve(UUID()) { _ in throw FetchFailure() }
        guard case .failed = result else {
            Issue.record("expected .failed, got \(result)")
            return
        }
    }
}

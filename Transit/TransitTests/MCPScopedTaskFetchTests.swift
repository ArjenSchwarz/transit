#if os(macOS)
import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2455: a task read by identifier loads only the rows it needs, and returns
/// exactly what the whole-table read returns.
@MainActor @Suite(.serialized)
struct MCPScopedTaskFetchTests {
    struct Store {
        let owner: TestModelContainer
        let tasks: [TransitTask]
    }

    /// Counts what a capture loads: whole-table fetches, and rows from scoped fetches.
    final class Loads {
        var wholeTableFetches = 0
        var scopedRows = 0
    }

    // MARK: - Only the needed rows are loaded

    @Test(arguments: ["summary", "full"])
    func singleTaskReadDoesNotLoadTheTaskTable(detail: String) throws {
        let store = try makeStore()
        let loads = Loads()
        // Task 30 has no links, no comments and no duplicates.
        _ = try records(["displayId": 30, "detailLevel": detail, "includeComments": false, "limit": 10],
                        builder: countingBuilder(store.owner, loads))
        #expect(loads.wholeTableFetches == 0)
        // Its own row (by display ID, by UUID and for the link graph) plus the tasks at the ends of links.
        #expect(loads.scopedRows > 0 && loads.scopedRows < 40, "loaded \(loads.scopedRows) of \(store.tasks.count)")
    }

    @Test func batchReadsDoNotLoadTheTaskTable() throws {
        let store = try makeStore()
        for selector in [["displayIds": [1, 30, 31, 999]],
                         ["taskIds": [store.tasks[29].id.uuidString, UUID().uuidString]]] as [[String: Any]] {
            let loads = Loads()
            var args = selector
            args.merge(["detailLevel": "full", "includeComments": true, "limit": 10]) { current, _ in current }
            _ = try records(args, builder: countingBuilder(store.owner, loads))
            #expect(loads.wholeTableFetches == 0)
            #expect(loads.scopedRows < 60)
        }
    }

    @Test func filteredListStillLoadsTheTaskTable() throws {
        let store = try makeStore()
        let loads = Loads()
        _ = try records(["status": ["done"], "detailLevel": "summary", "includeComments": false, "limit": 10],
                        builder: countingBuilder(store.owner, loads))
        #expect(loads.wholeTableFetches == 1)
        #expect(loads.scopedRows == 0)
    }

    // MARK: - Same output as the whole-table read

    @Test func identifierReadsMatchTheWholeTableRead() throws {
        let store = try makeStore()
        var cases: [[String: Any]] = []
        // 1-2 dependency, 3 shares a UUID with 50, 4 links to 3, 7 is a duplicated display ID,
        // 10-11 dependency cycle, 12-13 duplicate-of, 14-15 association, 16 links to a missing task,
        // 17 has a milestone, 21-22-23 dependency chain, 24-26-27 three-task cycle with 28 hanging
        // off it, 30 is plain, 999 does not exist.
        for id in [1, 2, 3, 4, 7, 10, 11, 12, 13, 14, 16, 17, 21, 22, 23, 24, 27, 28, 30, 50, 999] {
            for detail in ["summary", "full"] {
                for comments in [false, true] {
                    cases.append(["displayId": id, "detailLevel": detail, "includeComments": comments, "limit": 10])
                }
            }
        }
        let common: [String: Any] = ["detailLevel": "full", "includeComments": true, "limit": 10]
        let extra: [[String: Any]] = [
            ["displayId": 2, "status": ["idea"]], ["displayId": 2, "status": ["done"]],
            ["displayId": 2, "unblocked": true], ["displayId": 2, "unblocked": false],
            ["displayId": 1, "hasLinks": true], ["displayId": 30, "hasLinks": true],
            ["displayId": 17, "milestone": "M1"], ["displayId": 17, "milestone": "missing"],
            ["displayIds": [1, 3, 7, 50, 999, 2, 12]],
            ["taskIds": [store.tasks[0].id.uuidString, store.tasks[2].id.uuidString, UUID().uuidString,
                         store.tasks[11].id.uuidString, store.tasks[9].id.uuidString]]
        ]
        cases += extra.map { $0.merging(common) { current, _ in current } }
        for args in cases {
            let scoped = outcome(args, builder: MCPReadCaptureBuilder(container: store.owner.container))
            let whole = outcome(args, builder: MCPReadCaptureBuilder(container: store.owner.container,
                                                                     scopedTaskFetch: nil))
            #expect(scoped == whole, "differs for \(args): \(Self.firstDifference(scoped, whole))")
            #expect(!scoped.hasPrefix("failure:"), "unexpected failure for \(args): \(scoped)")
        }
    }

    @Test func taskWithConsolidationHistoryFallsBackToTheWholeTable() async throws {
        let fixture = try TaskConsolidationCommitFixture()
        _ = await fixture.execute()
        let owner = fixture.base.owner
        let id = fixture.base.source.id.uuidString
        let full: [String: Any] = ["taskIds": [id], "detailLevel": "full", "includeComments": true, "limit": 10]
        let loads = Loads()
        let scoped = outcome(full, builder: countingBuilder(owner, loads))
        #expect(loads.wholeTableFetches == 1)
        #expect(scoped == outcome(full, builder: MCPReadCaptureBuilder(container: owner.container,
                                                                       scopedTaskFetch: nil)))
        #expect(scoped.contains("consolidationHistory"))
        // A summary read reports no history, so it stays scoped.
        let summaryLoads = Loads()
        let summary: [String: Any] = ["taskIds": [id], "detailLevel": "summary", "includeComments": false,
                                      "limit": 10]
        _ = try records(summary, builder: countingBuilder(owner, summaryLoads))
        #expect(summaryLoads.wholeTableFetches == 0)
    }

    // MARK: - Helpers

    private func countingBuilder(_ owner: TestModelContainer, _ loads: Loads) -> MCPReadCaptureBuilder {
        MCPReadCaptureBuilder(container: owner.container, fetchTasks: { context in
            loads.wholeTableFetches += 1
            return try context.fetch(FetchDescriptor<TransitTask>())
        }, scopedTaskFetch: { context, descriptor in
            let rows = try context.fetch(descriptor)
            loads.scopedRows += rows.count
            return rows
        })
    }

    /// Builds the request the way `MCPReadService` does, captures and projects.
    private func records(_ args: [String: Any], builder: MCPReadCaptureBuilder) throws -> [[String: Any]] {
        let query = try MCPTaskQueryRequest.parse(args)
        let request = MCPReadService.captureRequest(
            tool: "query_tasks", arguments: args,
            selection: .tasks(detail: query.detailLevel == "full" ? .fullRecord : .summary),
            includeComments: query.includeComments, query: query)
        return try MCPReadProjection.tasks(builder.capture(request), request: query, arguments: args)
    }

    /// The projected records as canonical JSON, or the error.
    private func outcome(_ args: [String: Any], builder: MCPReadCaptureBuilder) -> String {
        do {
            let value = Self.normalized(try records(args, builder: builder))
            let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
            return String(bytes: data, encoding: .utf8) ?? "failure: encoding"
        } catch let error as MCPTaskQueryError {
            return "query error: \(error.code)"
        } catch {
            return "failure: \(error)"
        }
    }

    /// The text around the first character at which two outcomes differ.
    private static func firstDifference(_ left: String, _ right: String) -> String {
        let (first, second) = (Array(left), Array(right))
        let index = zip(first, second).enumerated().first { $0.element.0 != $0.element.1 }?.offset
            ?? min(first.count, second.count)
        func excerpt(_ text: [Character]) -> String {
            String(text[max(0, index - 60)..<min(text.count, index + 100)])
        }
        return "scoped …\(excerpt(first))… whole …\(excerpt(second))…"
    }

    /// Removes what legitimately varies between two captures of the same store: the evaluation
    /// timestamp, and the key order inside a link's encoded `physicalIdentity`.
    private static func normalized(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, member) in object where key != "evaluatedAt" {
                result[key] = key == "physicalIdentity" ? identity(member) : normalized(member)
            }
            return result
        }
        if let array = value as? [Any] { return array.map(normalized) }
        return value
    }

    private static func identity(_ value: Any) -> Any {
        guard let text = value as? String, let data = Data(base64Encoded: text),
              let object = try? JSONSerialization.jsonObject(with: data),
              let sorted = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        else { return value }
        return String(bytes: sorted, encoding: .utf8) ?? text
    }

    /// 120 tasks with display IDs 1...120, plus the special rows listed in
    /// `identifierReadsMatchTheWholeTableRead`.
    private func makeStore() throws -> Store {
        let owner = try TestModelContainer()
        let context = owner.context
        let project = Project(name: "P", description: "", gitRepo: nil, colorHex: "#123456")
        context.insert(project)
        let milestone = Milestone(name: "M1", description: nil, project: project, displayID: .permanent(1))
        context.insert(milestone)
        var tasks: [TransitTask] = []
        for number in 1...120 {
            let task = TransitTask(name: "Task \(number)", description: "description \(number)", type: .bug,
                                   project: project, displayID: .permanent(number))
            context.insert(task)
            if number % 5 == 0 { task.statusRawValue = "done" }
            tasks.append(task)
        }
        func task(_ number: Int) -> TransitTask { tasks[number - 1] }
        task(17).milestone = milestone
        // A second row with display ID 7, and a row (display ID 50's twin) sharing task 3's UUID.
        context.insert(TransitTask(name: "Second 7", description: nil, type: .bug, project: project,
                                   displayID: .permanent(7)))
        task(50).id = task(3).id
        for (kind, source, target) in [("dependency", 1, 2), ("dependency", 4, 3), ("dependency", 10, 11),
                                       ("dependency", 11, 10), ("duplicate", 12, 13), ("association", 14, 15),
                                       ("dependency", 21, 22), ("dependency", 22, 23), ("dependency", 24, 26),
                                       ("dependency", 26, 27), ("dependency", 27, 24), ("dependency", 27, 28)] {
            context.insert(TaskLinkOccurrence(id: UUID(), kindRawValue: kind, sourceTaskID: task(source).id,
                                              targetTaskID: task(target).id, createdAt: Date(timeIntervalSince1970: 1)))
        }
        context.insert(TaskLinkOccurrence(id: UUID(), kindRawValue: "dependency", sourceTaskID: task(16).id,
                                          targetTaskID: UUID(), createdAt: Date(timeIntervalSince1970: 1)))
        for number in [1, 3, 50, 12] {
            context.insert(Transit.Comment(content: "comment on \(number)", authorName: "fixture", isAgent: true,
                                           task: task(number)))
        }
        try context.save()
        return Store(owner: owner, tasks: tasks)
    }
}
#endif

import Foundation
import SwiftData
import Testing
@testable import Transit

/// Regression coverage for T-2179: a duplicate-name pass deferred by unrelated
/// unsaved changes must be retryable once the shared context is clean again,
/// without waiting for a lifecycle event or another name change.
@MainActor
@Suite(.serialized)
struct DeferredNameReconciliationRetryTests {

    private func makeMilestoneService(_ context: ModelContext) -> MilestoneService {
        MilestoneService(
            modelContext: context,
            displayIDAllocator: DisplayIDAllocator(
                store: InMemoryCounterStore(initialNextDisplayID: 1),
                isCloudSyncActive: false
            )
        )
    }

    @Test("Deferred milestone reconciliation completes on retry after the context is saved")
    func milestoneRetryAfterContextSaved() throws {
        let context = try TestModelContainer().context
        let project = Project(name: "Test", description: "", gitRepo: nil, colorHex: "#FF0000")
        context.insert(project)
        let first = Milestone(name: "Beta", description: nil, project: project, displayID: .provisional)
        first.creationDate = Date(timeIntervalSince1970: 1)
        let second = Milestone(name: "beta", description: nil, project: project, displayID: .provisional)
        second.creationDate = Date(timeIntervalSince1970: 2)
        context.insert(first)
        context.insert(second)
        try context.save()

        let service = makeMilestoneService(context)
        project.name = "Edited"  // unrelated unsaved edit
        #expect(try service.reconcileDuplicateNames() == 0)
        #expect(second.name == "beta", "Deferred while the context is dirty")
        #expect(service.isNameReconciliationDeferred)

        try context.save()
        service.retryDeferredNameReconciliation()

        #expect(second.name != "beta", "Retry must reconcile once the context is clean")
        #expect(first.name == "Beta")
        #expect(!service.isNameReconciliationDeferred)
    }

    @Test("Deferred project reconciliation completes on retry after the context is saved")
    func projectRetryAfterContextSaved() throws {
        let context = try TestModelContainer().context
        let first = Project(name: "Alpha", description: "", gitRepo: nil, colorHex: "#FF0000")
        let second = Project(name: "alpha", description: "", gitRepo: nil, colorHex: "#00FF00")
        context.insert(first)
        context.insert(second)
        try context.save()

        let service = ProjectService(modelContext: context)
        first.colorHex = "#0000FF"
        #expect(try service.reconcileDuplicateNames() == 0)
        #expect(service.isNameReconciliationDeferred)

        try context.save()
        service.retryDeferredNameReconciliation()

        #expect(Set([first.name, second.name].map { $0.lowercased() }).count == 2)
        #expect(!service.isNameReconciliationDeferred)
    }

    @Test("Retry does nothing when no pass was deferred")
    func retryWithoutDeferralIsNoOp() throws {
        let context = try TestModelContainer().context
        let service = makeMilestoneService(context)
        service.retryDeferredNameReconciliation()
        #expect(!service.isNameReconciliationDeferred)
    }
}

import Foundation
import SwiftData
import Testing
@testable import Transit

/// Regression coverage for T-2068: local duplicate-name repair must not depend on
/// iCloud Sync being active.
@MainActor
@Suite(.serialized)
struct MilestoneSyncOffReconciliationTests {

    @Test("Milestone promotion reconciles duplicate names with sync off, leaving provisional IDs and counter untouched")
    func promoteProvisionalMilestones_withSyncOff_reconcilesNamesOnly() async throws {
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

        let store = InMemoryCounterStore(initialNextDisplayID: 1)
        let service = MilestoneService(
            modelContext: context,
            displayIDAllocator: DisplayIDAllocator(store: store, isCloudSyncActive: false)
        )

        await service.promoteProvisionalMilestones()

        let names = [first.name, second.name].map { $0.lowercased() }
        #expect(Set(names).count == 2, "Duplicate milestone names must be reconciled while sync is off")
        #expect(first.name == "Beta", "The older milestone keeps its name")
        #expect(second.name != "beta", "The later-created milestone is the one renamed")
        #expect(first.permanentDisplayId == nil && second.permanentDisplayId == nil)
        let untouched = await store.wasNeverAccessed
        #expect(untouched, "Counter store must not be accessed while sync is off")
    }
}

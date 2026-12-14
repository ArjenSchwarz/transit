import Foundation
import SwiftData
import Testing
@testable import Transit

/// T-2179: covers the trigger, not only the retry. These tests do real saves and
/// rollbacks and drive the same `DeferredNameReconciliationRetrier` the app installs.
@MainActor
@Suite(.serialized)
struct DeferredNameReconciliationTriggerTests {

    @MainActor
    private struct Rig {
        let fixture: TestModelContainer
        let projectService: ProjectService
        let milestoneService: MilestoneService
        let retrier: DeferredNameReconciliationRetrier
        let project: Project
        let first: Milestone
        let second: Milestone

        var context: ModelContext { fixture.context }
    }

    /// One project with two same-named milestones, saved, with the retrier installed.
    private func makeRig() throws -> Rig {
        let fixture = try TestModelContainer()
        let context = fixture.context
        let project = Project(name: "Test", description: "", gitRepo: nil, colorHex: "#FF0000")
        context.insert(project)
        let first = Milestone(name: "Beta", description: nil, project: project, displayID: .provisional)
        first.creationDate = Date(timeIntervalSince1970: 1)
        let second = Milestone(name: "beta", description: nil, project: project, displayID: .provisional)
        second.creationDate = Date(timeIntervalSince1970: 2)
        context.insert(first)
        context.insert(second)
        try context.save()

        let projectService = ProjectService(modelContext: context)
        let milestoneService = MilestoneService(
            modelContext: context,
            displayIDAllocator: DisplayIDAllocator(
                store: InMemoryCounterStore(initialNextDisplayID: 1),
                isCloudSyncActive: false
            )
        )
        let retrier = DeferredNameReconciliationRetrier(
            modelContext: context, projectService: projectService, milestoneService: milestoneService)
        return Rig(
            fixture: fixture, projectService: projectService, milestoneService: milestoneService,
            retrier: retrier, project: project, first: first, second: second)
    }

    /// Runs the retry the retrier queued from a notification. Main-actor jobs run in
    /// submission order, so a task queued after the notification finishes after it.
    private func drainMainActor() async {
        for _ in 0..<3 { await Task { @MainActor in }.value }
    }

    /// The project's name as committed to the store, read through a separate context.
    private func savedProjectName(_ rig: Rig) throws -> String? {
        let id = rig.project.id
        let descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
        return try ModelContext(rig.fixture.container).fetch(descriptor).first?.name
    }

    private final class Deliveries: @unchecked Sendable {
        let context: ModelContext
        var hasChangesAtDelivery: [Bool] = []
        var wasSameContext: [Bool] = []
        var wasMainThread: [Bool] = []

        init(context: ModelContext) { self.context = context }

        func observe(_ name: Notification.Name) -> any NSObjectProtocol {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [self] note in
                guard (note.object as? ModelContext) === context else { return }
                hasChangesAtDelivery.append(context.hasChanges)
                wasSameContext.append(true)
                wasMainThread.append(Thread.isMainThread)
            }
        }
    }

    // MARK: - Platform behaviour the trigger depends on

    @Test("A real save posts didSave synchronously, after the context is clean")
    func didSaveIsPostedSynchronouslyWithCleanContext() throws {
        let context = try TestModelContainer().context
        let deliveries = Deliveries(context: context)
        let token = deliveries.observe(ModelContext.didSave)
        defer { NotificationCenter.default.removeObserver(token) }

        let project = Project(name: "Test", description: "", gitRepo: nil, colorHex: "#FF0000")
        context.insert(project)
        try context.save()
        #expect(deliveries.hasChangesAtDelivery == [false], "Posted once, inside save(), with a clean context")
        #expect(deliveries.wasMainThread == [true])

        project.name = "Edited"
        try context.save()
        #expect(deliveries.hasChangesAtDelivery == [false, false])

        try context.save()
        #expect(deliveries.hasChangesAtDelivery.count == 2, "A save with nothing to save posts nothing")

        project.name = "Discarded"
        context.rollback()
        #expect(!context.hasChanges)
        #expect(deliveries.hasChangesAtDelivery.count == 2, "A rollback posts no didSave")
    }

    @Test("safeRollback posts didSafeRollback synchronously, after the context is clean")
    func safeRollbackPostsWithCleanContext() throws {
        let context = try TestModelContainer().context
        let project = Project(name: "Test", description: "", gitRepo: nil, colorHex: "#FF0000")
        context.insert(project)
        try context.save()
        let deliveries = Deliveries(context: context)
        let token = deliveries.observe(ModelContext.didSafeRollback)
        defer { NotificationCenter.default.removeObserver(token) }

        project.name = "Discarded"
        context.safeRollback()

        #expect(deliveries.hasChangesAtDelivery == [false])
        #expect(project.name == "Test")
    }

    // MARK: - Retrier

    @Test("Saving the blocking edit retries the deferred pass without another trigger")
    func saveOfBlockingEditRetries() async throws {
        let rig = try makeRig()
        let saves = Deliveries(context: rig.context)
        let token = saves.observe(ModelContext.didSave)
        defer { NotificationCenter.default.removeObserver(token) }

        rig.project.name = "Edited"  // another editor's unsaved change
        #expect(try rig.milestoneService.reconcileDuplicateNames() == 0)
        #expect(rig.milestoneService.isNameReconciliationDeferred)

        try rig.context.save()
        #expect(rig.second.name == "beta", "The retry does not run inside the editor's save")
        await drainMainActor()

        #expect(rig.second.name != "beta")
        #expect(rig.first.name == "Beta")
        #expect(!rig.milestoneService.isNameReconciliationDeferred)
        #expect(!rig.context.hasChanges)
        #expect(try savedProjectName(rig) == "Edited")

        await drainMainActor()
        #expect(saves.hasChangesAtDelivery.count == 2, "The editor's save plus one reconcile save; no loop")
        withExtendedLifetime(rig.retrier) {}
    }

    @Test("Discarding the blocking edit retries the deferred pass without committing it")
    func rollbackOfBlockingEditRetries() async throws {
        let rig = try makeRig()
        let duplicate = Project(name: "test", description: "", gitRepo: nil, colorHex: "#00FF00")
        rig.context.insert(duplicate)
        try rig.context.save()

        rig.project.name = "Edited"  // another editor's unsaved change
        #expect(try rig.projectService.reconcileDuplicateNames() == 0)
        #expect(try rig.milestoneService.reconcileDuplicateNames() == 0)
        #expect(rig.projectService.isNameReconciliationDeferred)

        rig.context.safeRollback()
        await drainMainActor()

        #expect(Set([rig.project.name, duplicate.name].map { $0.lowercased() }).count == 2)
        #expect(rig.second.name != "beta")
        #expect(!rig.projectService.isNameReconciliationDeferred)
        #expect(!rig.milestoneService.isNameReconciliationDeferred)
        #expect([rig.project.name, duplicate.name].allSatisfy { !$0.contains("Edited") })
        withExtendedLifetime(rig.retrier) {}
    }

    @Test("The retry stays deferred, and commits nothing, while the context is dirty")
    func retryNeverCommitsUnsavedChanges() async throws {
        let rig = try makeRig()
        rig.project.name = "Edited"  // another editor's unsaved change
        #expect(try rig.milestoneService.reconcileDuplicateNames() == 0)

        // A save on a different context does not clean the shared one.
        let other = ModelContext(rig.fixture.container)
        other.insert(Project(name: "Other", description: "", gitRepo: nil, colorHex: "#0000FF"))
        try other.save()
        await drainMainActor()
        #expect(rig.milestoneService.isNameReconciliationDeferred)
        #expect(rig.second.name == "beta")
        #expect(try savedProjectName(rig) == "Test")

        // The editor saves, and a second edit starts before the retry runs.
        try rig.context.save()
        rig.project.name = "Edited again"
        await drainMainActor()
        #expect(rig.milestoneService.isNameReconciliationDeferred)
        #expect(rig.second.name == "beta")
        #expect(try savedProjectName(rig) == "Edited", "The retry must not commit the second edit")

        try rig.context.save()
        await drainMainActor()
        #expect(rig.second.name != "beta")
        #expect(!rig.milestoneService.isNameReconciliationDeferred)
        withExtendedLifetime(rig.retrier) {}
    }
}

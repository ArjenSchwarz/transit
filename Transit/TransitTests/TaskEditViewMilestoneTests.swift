import Foundation
import SwiftData
import Testing
@testable import Transit

@MainActor @Suite(.serialized)
struct TaskEditViewMilestoneTests {

    private func makeMilestoneService() throws -> (MilestoneService, ModelContext) {
        let testContainer = try TestModelContainer()
        let context = testContainer.context
        let allocator = DisplayIDAllocator(store: InMemoryCounterStore())
        let service = MilestoneService(modelContext: context, displayIDAllocator: allocator)
        return (service, context)
    }

    private func makeProject(in context: ModelContext, name: String = "Test Project") -> Project {
        let project = Project(name: name, description: "A test project", gitRepo: nil, colorHex: "#FF0000")
        context.insert(project)
        return project
    }

    @Test func availableMilestonesIncludesSelectedClosedMilestone() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let project = makeProject(in: context)
        let openMilestone = try await milestoneService.createMilestone(name: "Open", description: nil, project: project)
        let doneMilestone = try await milestoneService.createMilestone(name: "Done", description: nil, project: project)
        try milestoneService.updateStatus(doneMilestone, to: .done)

        let availableMilestones = TaskEditView.availableMilestones(
            project: project,
            selectedMilestone: doneMilestone,
            milestoneService: milestoneService
        )

        #expect(Set(availableMilestones.map(\.id)) == [openMilestone.id, doneMilestone.id])
    }

    @Test func availableMilestonesDoesNotDuplicateSelectedOpenMilestone() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let project = makeProject(in: context)
        let openMilestone = try await milestoneService.createMilestone(name: "Open", description: nil, project: project)

        let availableMilestones = TaskEditView.availableMilestones(
            project: project,
            selectedMilestone: openMilestone,
            milestoneService: milestoneService
        )

        #expect(availableMilestones.map(\.id) == [openMilestone.id])
    }

    @Test func availableMilestonesExcludesSelectedMilestoneFromAnotherProject() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let currentProject = makeProject(in: context, name: "Current")
        let otherProject = makeProject(in: context, name: "Other")
        let openMilestone = try await milestoneService.createMilestone(
            name: "Open",
            description: nil,
            project: currentProject
        )
        let otherMilestone = try await milestoneService.createMilestone(
            name: "Other Closed",
            description: nil,
            project: otherProject
        )
        try milestoneService.updateStatus(otherMilestone, to: .done)

        let availableMilestones = TaskEditView.availableMilestones(
            project: currentProject,
            selectedMilestone: otherMilestone,
            milestoneService: milestoneService
        )

        #expect(availableMilestones.map(\.id) == [openMilestone.id])
    }

    /// A rebase merges fields independently, so "Use Updated Values" can pair an
    /// externally moved project with a milestone the user picked under the old
    /// one. Carrying that pair into the draft makes every later save fail
    /// `MilestoneService` project-match validation, so the milestone is dropped.
    @Test func rebasedMilestoneIsDroppedWhenItBelongsToAnotherProject() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let originalProject = makeProject(in: context, name: "Original")
        let externalProject = makeProject(in: context, name: "Moved elsewhere")
        let userPick = try await milestoneService.createMilestone(
            name: "Picked by the user",
            description: nil,
            project: originalProject
        )

        let rebased = TaskEditView.rebasedMilestone(
            milestoneID: userPick.id,
            projectID: externalProject.id,
            candidates: [userPick, nil]
        )

        #expect(rebased == nil)
    }

    /// The ordinary case: the rebased milestone still belongs to the rebased
    /// project, so the user's non-conflicting pick survives the rebase.
    @Test func rebasedMilestoneIsKeptWhenItMatchesTheRebasedProject() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let project = makeProject(in: context)
        let userPick = try await milestoneService.createMilestone(
            name: "Picked by the user",
            description: nil,
            project: project
        )

        let rebased = TaskEditView.rebasedMilestone(
            milestoneID: userPick.id,
            projectID: project.id,
            candidates: [userPick, nil]
        )

        #expect(rebased?.id == userPick.id)
    }

    /// An externally assigned milestone is resolved from the live task when the
    /// user never picked one.
    @Test func rebasedMilestoneResolvesTheLiveTaskMilestone() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let project = makeProject(in: context)
        let externalPick = try await milestoneService.createMilestone(
            name: "Assigned by MCP",
            description: nil,
            project: project
        )

        let rebased = TaskEditView.rebasedMilestone(
            milestoneID: externalPick.id,
            projectID: project.id,
            candidates: [nil, externalPick]
        )

        #expect(rebased?.id == externalPick.id)
    }

    /// No milestone in the rebased draft means no selection, regardless of what
    /// either side had before.
    @Test func rebasedMilestoneIsNilWhenTheDraftHasNoMilestone() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let project = makeProject(in: context)
        let candidate = try await milestoneService.createMilestone(
            name: "Previously selected",
            description: nil,
            project: project
        )

        let rebased = TaskEditView.rebasedMilestone(
            milestoneID: nil,
            projectID: project.id,
            candidates: [candidate, nil]
        )

        #expect(rebased == nil)
    }

    // MARK: - T-2266: project change clears the milestone

    /// A -> B -> pick B milestone -> A must not keep the B milestone selected.
    @Test func returningToOriginalProjectClearsMilestoneSelectedUnderOtherProject() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let projectA = makeProject(in: context, name: "A")
        let projectB = makeProject(in: context, name: "B")
        let bMilestone = try await milestoneService.createMilestone(name: "B1", description: nil, project: projectB)

        let result = TaskEditView.milestoneAfterProjectChange(
            from: projectB.id,
            to: projectA.id,
            current: bMilestone
        )

        #expect(result == nil)
    }

    @Test func switchingToAnotherProjectClearsMilestone() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let projectA = makeProject(in: context, name: "A")
        let projectB = makeProject(in: context, name: "B")
        let aMilestone = try await milestoneService.createMilestone(name: "A1", description: nil, project: projectA)

        let result = TaskEditView.milestoneAfterProjectChange(
            from: projectA.id,
            to: projectB.id,
            current: aMilestone
        )

        #expect(result == nil)
    }

    /// The picker's initial population (nil -> task's project) keeps the loaded milestone.
    @Test func initialProjectPopulationKeepsMilestone() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let projectA = makeProject(in: context, name: "A")
        let aMilestone = try await milestoneService.createMilestone(name: "A1", description: nil, project: projectA)

        let result = TaskEditView.milestoneAfterProjectChange(from: nil, to: projectA.id, current: aMilestone)

        #expect(result?.id == aMilestone.id)
    }

    /// A milestone that already belongs to the new project is not stale. Only a
    /// programmatic change sets the project and its milestone together.
    @Test func milestoneBelongingToTheNewProjectIsKept() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let projectA = makeProject(in: context, name: "A")
        let projectB = makeProject(in: context, name: "B")
        let bMilestone = try await milestoneService.createMilestone(name: "B1", description: nil, project: projectB)

        let result = TaskEditView.milestoneAfterProjectChange(
            from: projectA.id,
            to: projectB.id,
            current: bMilestone
        )

        #expect(result?.id == bMilestone.id)
    }

    /// "Use Updated Values" after a peer moved the task to B and gave it a B
    /// milestone: the rebase sets project and milestone together, then the
    /// project `onChange` runs. Clearing there would make the next save remove
    /// the peer's milestone as if the user had unset it.
    @Test func rebaseOntoPeerMovedProjectKeepsThePeerMilestone() async throws {
        let (milestoneService, context) = try makeMilestoneService()
        let projectA = makeProject(in: context, name: "A")
        let projectB = makeProject(in: context, name: "B")
        let peerMilestone = try await milestoneService.createMilestone(name: "B1", description: nil, project: projectB)

        func snapshot(name: String, projectID: UUID, milestoneID: UUID?) -> TaskEditSnapshot {
            TaskEditSnapshot(
                name: name, description: "", type: .feature, priority: .medium, status: .idea,
                projectID: projectID, milestoneID: milestoneID, metadata: [:]
            )
        }
        let merge = TaskEditMerge(
            original: snapshot(name: "Loaded", projectID: projectA.id, milestoneID: nil),
            edited: snapshot(name: "Mine", projectID: projectA.id, milestoneID: nil),
            live: snapshot(name: "Theirs", projectID: projectB.id, milestoneID: peerMilestone.id)
        )
        let rebased = merge.rebasedEdited
        let rebasedMilestone = TaskEditView.rebasedMilestone(
            milestoneID: rebased.milestoneID,
            projectID: rebased.projectID,
            candidates: [nil, peerMilestone]
        )

        let result = TaskEditView.milestoneAfterProjectChange(
            from: projectA.id,
            to: rebased.projectID,
            current: rebasedMilestone
        )

        #expect(rebased.projectID == projectB.id)
        #expect(result?.id == peerMilestone.id)
    }
}

import Foundation
import SwiftData

/// Validates a task-creation milestone from both state sources that can be
/// current: the live context preserves pending local updates, while a fresh
/// context observes a peer's committed update even when the live model is
/// clean but stale. Every observed record must still be open and scoped to
/// `projectID`; a fetch error fails closed before task insertion. [T-2037]
///
/// A milestone that is pending-deleted locally, missing from the live context,
/// or persisted but absent from the committed view (peer deletion) is rejected.
/// The committed miss matters when the live milestone has a pending local edit:
/// the live fetch then still returns the stale object after a peer deleted the
/// row. A milestone inserted but not yet saved is exempt from the committed
/// check because it cannot exist there yet; its live copy is still checked for
/// project and status. [T-2343]
enum TaskCreationMilestoneValidator {
    static func validate(
        _ milestone: Milestone?,
        projectID: UUID,
        in modelContext: ModelContext
    ) throws {
        guard let milestone else { return }

        let milestoneID = milestone.id
        // Checked before fetching: a pending local delete can still be returned
        // by a fetch until the context is saved.
        if modelContext.deletedModelsArray.contains(where: { ($0 as? Milestone)?.id == milestoneID }) {
            throw TaskService.Error.milestoneNotOpen
        }

        let descriptor = FetchDescriptor<Milestone>(
            predicate: #Predicate { $0.id == milestoneID }
        )
        guard let liveMilestone = try modelContext.fetch(descriptor).first else {
            throw TaskService.Error.milestoneNotOpen
        }
        var currentMilestones = [liveMilestone]

        let isPendingInsert = modelContext.insertedModelsArray.contains { ($0 as? Milestone)?.id == milestoneID }
        if !isPendingInsert {
            guard let committedMilestone = try ModelContext(modelContext.container).fetch(descriptor).first else {
                throw TaskService.Error.milestoneNotOpen
            }
            currentMilestones.append(committedMilestone)
        }

        for currentMilestone in currentMilestones {
            guard currentMilestone.project?.id == projectID else {
                throw TaskService.Error.milestoneProjectMismatch
            }
            guard currentMilestone.status == .open else {
                throw TaskService.Error.milestoneNotOpen
            }
        }
    }
}

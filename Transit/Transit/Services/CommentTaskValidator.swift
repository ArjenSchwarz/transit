import Foundation
import SwiftData

/// Validates that a task remains usable at the comment persistence boundary.
///
/// Mirrors `CreationProjectValidator`: the live context preserves pending
/// inserts and deletes, while a transient context observes peer-committed
/// deletion even when the live context still has a stale registered object.
/// Fetch failures propagate so callers fail closed.
enum CommentTaskValidator {
    static func validate<E: Error>(
        _ task: TransitTask,
        in modelContext: ModelContext,
        error: @autoclosure () -> E
    ) throws {
        guard try exists(task, in: modelContext) else {
            throw error()
        }
    }

    private static func exists(
        _ task: TransitTask,
        in modelContext: ModelContext
    ) throws -> Bool {
        let taskID = task.id

        if modelContext.deletedModelsArray.contains(where: {
            ($0 as? TransitTask)?.id == taskID
        }) {
            return false
        }

        // Pending inserts are absent from committed storage but still valid.
        if modelContext.insertedModelsArray.contains(where: {
            ($0 as? TransitTask)?.id == taskID
        }) {
            return true
        }

        let descriptor = FetchDescriptor<TransitTask>(
            predicate: #Predicate { $0.id == taskID }
        )
        return try ModelContext(modelContext.container).fetch(descriptor).first != nil
    }
}

import Foundation

/// Outcome of resolving a task UUID for the task-detail window.
/// A fetch failure is kept distinct from a successful empty fetch.
enum TaskDetailResolution {
    case found(TransitTask)
    case notFound
    case failed

    @MainActor
    static func resolve(_ id: UUID, using lookup: (UUID) throws -> TransitTask?) -> TaskDetailResolution {
        do {
            if let task = try lookup(id) { return .found(task) }
            return .notFound
        } catch {
            return .failed
        }
    }
}

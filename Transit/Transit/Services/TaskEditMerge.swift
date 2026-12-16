import Foundation
import SwiftData

/// A field of a task that `TaskEditView` can edit.
///
/// Declaration order is the order fields are listed to the user when they
/// conflict, so keep it aligned with the form layout.
nonisolated enum TaskEditField: EditableField {
    case name
    case description
    case type
    case priority
    case status
    case project
    case milestone
    case metadata

    /// Human-facing label used when telling the user which fields conflict.
    var displayName: String {
        switch self {
        case .name: "Name"
        case .description: "Description"
        case .type: "Type"
        case .priority: "Priority"
        case .status: "Status"
        case .project: "Project"
        case .milestone: "Milestone"
        case .metadata: "Metadata"
        }
    }
}

// MARK: - Snapshot

/// A value copy of every field `TaskEditView` can edit.
///
/// Taken three times per save: once when the editor loads (the baseline), once
/// from the form's `@State` (what the user is submitting), and once from the
/// task itself at save time (what is stored right now).
nonisolated struct TaskEditSnapshot: EditSnapshot {
    var name: String
    var description: String
    var type: TaskType
    var priority: TaskPriority
    var status: TaskStatus
    var projectID: UUID?
    var milestoneID: UUID?
    var metadata: [String: String]

    /// Reads the task's stored values.
    init(task: TransitTask) {
        self.init(
            name: task.name,
            description: task.taskDescription ?? "",
            type: task.type,
            priority: task.priority,
            status: task.status,
            projectID: task.project?.id,
            milestoneID: task.milestone?.id,
            metadata: task.metadata
        )
    }

    /// Strings are normalised the way the form normalises its input, so loading
    /// a task and saving it again without typing reports no change even when the
    /// stored value carries whitespace the form would have trimmed.
    init(
        name: String,
        description: String,
        type: TaskType,
        priority: TaskPriority,
        status: TaskStatus,
        projectID: UUID?,
        milestoneID: UUID?,
        metadata: [String: String]
    ) {
        self.name = name.trimmedForFormInput()
        self.description = description.trimmedForFormInput()
        self.type = type
        self.priority = priority
        self.status = status
        self.projectID = projectID
        self.milestoneID = milestoneID
        self.metadata = metadata
    }

    /// Whether this snapshot and `other` hold different values for `field`.
    func differs(from other: TaskEditSnapshot, in field: TaskEditField) -> Bool {
        switch field {
        case .name: name != other.name
        case .description: description != other.description
        case .type: type != other.type
        case .priority: priority != other.priority
        case .status: status != other.status
        case .project: projectID != other.projectID
        case .milestone: milestoneID != other.milestoneID
        case .metadata: metadata != other.metadata
        }
    }

    /// Returns a copy with `field` taken from `other`.
    func replacing(_ field: TaskEditField, withValueFrom other: TaskEditSnapshot) -> TaskEditSnapshot {
        var copy = self
        switch field {
        case .name: copy.name = other.name
        case .description: copy.description = other.description
        case .type: copy.type = other.type
        case .priority: copy.priority = other.priority
        case .status: copy.status = other.status
        case .project: copy.projectID = other.projectID
        case .milestone: copy.milestoneID = other.milestoneID
        case .metadata: copy.metadata = other.metadata
        }
        return copy
    }
}

// MARK: - Merge

/// Three-way comparison deciding what a task-editor save should write.
///
/// The comparison itself lives in `EditMerge`, shared with the project and
/// milestone editors so all three resolve concurrent writes identically
/// (T-1817).
typealias TaskEditMerge = EditMerge<TaskEditSnapshot>

// MARK: - Save State

/// The project part of the task editor's save preflight.
///
/// The picker stores an ID while its options are live SwiftData models. A remote
/// delete can leave the ID intact after its model disappears, so a non-nil ID is
/// not enough to make an edit saveable.
nonisolated struct TaskEditProjectSelectionState: Equatable {
    let selectedProjectID: UUID?
    let resolvedProjectID: UUID?

    var isResolved: Bool {
        guard let selectedProjectID else { return false }
        return selectedProjectID == resolvedProjectID
    }

    var errorMessage: String {
        if selectedProjectID == nil {
            "Choose a project before saving."
        } else {
            "The selected project is no longer available. Choose another project and try again."
        }
    }

    /// Persistent in-form recovery guidance for a Save control that is
    /// intentionally disabled while the picker selection cannot be resolved.
    var recoveryMessage: String? {
        isResolved ? nil : errorMessage
    }

    var recoveryAccessibilityLabel: String? {
        guard let recoveryMessage else { return nil }
        return "Project selection error. \(recoveryMessage)"
    }

    var recoveryAccessibilityHint: String? {
        recoveryMessage == nil ? nil : "Select an available project to enable Save."
    }
}

// MARK: - Applier

/// Writes the fields a `TaskEditMerge` marks as changed, routing every mutation
/// through the services so validation and status side effects still run.
///
/// Nothing is persisted here — every call passes `save: false` so the caller can
/// commit the whole edit with a single `modelContext.save()` and roll it back as
/// a unit on failure.
struct TaskEditApplier {
    nonisolated enum Error: Swift.Error, Equatable, LocalizedError {
        case projectNotResolved

        var errorDescription: String? {
            switch self {
            case .projectNotResolved:
                "The selected project is no longer available."
            }
        }
    }

    /// Message for a failed save. A rejected milestone is actionable and a
    /// deleted task can never be saved, so both are named; every other failure
    /// keeps the generic retry text.
    static func saveFailureMessage(for error: Swift.Error) -> String {
        switch error {
        case TaskService.Error.milestoneNotOpen, TaskService.Error.milestoneProjectMismatch:
            "The selected milestone is no longer available. Choose another milestone and save again."
        case TaskService.Error.taskNotFound:
            "This task no longer exists, so it cannot be saved."
        default:
            "Could not save task. Please try again."
        }
    }

    let taskService: TaskService
    let milestoneService: MilestoneService

    func apply(
        _ merge: TaskEditMerge,
        edited: TaskEditSnapshot,
        to task: TransitTask,
        project: Project?,
        milestone: Milestone?
    ) throws {
        // A task deleted elsewhere has no context. Writing a relationship on it
        // would put it back, so it is rejected before any field is applied.
        guard let context = task.modelContext else { throw TaskService.Error.taskNotFound }

        // A changed project must be represented by a live model. Failing before
        // any other field is applied preserves the caller's atomic rollback.
        if merge.changed(.project) {
            guard let project, project.id == edited.projectID else {
                throw Error.projectNotResolved
            }
            // Moving project clears the milestone (Decision 6), so it goes first.
            if task.project?.id != project.id {
                try taskService.changeProject(task: task, to: project, save: false)
            }
        }

        // Unchanged fields are passed as nil, which `updateTask` reads as
        // "leave this alone" — that is what keeps a concurrent writer's value.
        let descriptionChanged = merge.changed(.description)
        try taskService.updateTask(
            task,
            name: merge.changed(.name) ? edited.name : nil,
            description: descriptionChanged && !edited.description.isEmpty ? edited.description : nil,
            // Disambiguates "user emptied the field" from "no change requested"
            // so an existing description can still be removed (T-854).
            clearDescription: descriptionChanged && edited.description.isEmpty,
            type: merge.changed(.type) ? edited.type : nil,
            metadata: merge.changed(.metadata) ? edited.metadata : nil,
            priority: merge.changed(.priority) ? edited.priority : nil,
            save: false
        )

        // "Changed" is relative to the editor's baseline. When the task already
        // holds the selection (another writer assigned it too) there is nothing
        // to write, so a milestone that closed since is not a reason to reject.
        if merge.changed(.milestone), task.milestone?.id != milestone?.id {
            // Clearing (nil) and unchanged assignments never reach this check.
            if let milestone {
                try Self.validateNewSelection(milestone, for: task, in: context)
            }
            try milestoneService.setMilestone(milestone, on: task, save: false)
        }

        if merge.changed(.status), edited.status != task.status {
            try taskService.updateStatus(task: task, to: edited.status, save: false)
        }
    }

    /// A newly selected milestone may have closed or been deleted since it was
    /// picked, in the live context or in a peer's commit (T-2128).
    private static func validateNewSelection(
        _ milestone: Milestone,
        for task: TransitTask,
        in context: ModelContext
    ) throws {
        guard let projectID = task.project?.id else { throw MilestoneService.Error.projectRequired }
        try TaskCreationMilestoneValidator.validate(milestone, projectID: projectID, in: context)
    }
}

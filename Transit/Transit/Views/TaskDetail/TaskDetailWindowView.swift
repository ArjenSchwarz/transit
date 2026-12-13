#if os(macOS)
import SwiftData
import SwiftUI

/// macOS-only wrapper that resolves a task UUID for use in a `Window` scene.
/// Manages the detail ↔ edit transition within the window.
struct TaskDetailWindowView: View {
    let taskID: UUID
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var retryCount = 0

    /// Not cached: the lookup runs on every body pass, so a transient failure
    /// can also clear on any other re-render, not only on Retry.
    private var resolution: TaskDetailResolution {
        _ = retryCount // Read so that bumping it in Retry invalidates the body.
        return TaskDetailResolution.resolve(taskID) {
            try TaskLinkNavigationResolver.resolve($0, in: modelContext)
        }
    }

    var body: some View {
        switch resolution {
        case .found(let task):
            if isEditing {
                TaskEditView(task: task, dismissAll: { isEditing = false })
            } else {
                TaskDetailView(task: task, dismissAll: { dismiss() }, onEdit: { isEditing = true })
            }
        case .notFound:
            ContentUnavailableView("Task Not Found", systemImage: "questionmark.circle")
        case .failed:
            ContentUnavailableView {
                Label("Couldn't Load Task", systemImage: "exclamationmark.triangle")
            } description: {
                Text("The task could not be read from storage. Try again.")
            } actions: {
                Button("Retry") { retryCount += 1 }
            }
        }
    }
}
#endif

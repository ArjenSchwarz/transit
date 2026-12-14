import Combine
import Foundation
import SwiftData

/// Retries duplicate-name reconciliation that deferred because the shared context
/// had unsaved changes, once that context is clean again (T-2179).
///
/// The context becomes clean through a save (`ModelContext.didSave`) or a discard
/// (`ModelContext.didSafeRollback`). Both are posted synchronously from inside the
/// call that cleaned the context, so the retry hops to the next main-actor turn
/// instead of reconciling and saving inside another workflow's save or error path.
/// If the context is dirty again by then, the pass defers again and the next save or
/// discard retries it.
///
/// Nothing polls or loops: the service retries are no-ops unless a pass was deferred,
/// and a pass clears that flag before it runs, so the notification from its own save
/// (or from the rollback of its own failed save) finds nothing to retry. A pass that
/// throws stays cleared and waits for the next lifecycle or name-change trigger. The
/// flag is set when a pass defers, before it looks for duplicates, so a retry may
/// find none.
@MainActor
final class DeferredNameReconciliationRetrier {
    private let projectService: ProjectService
    private let milestoneService: MilestoneService
    private var subscription: AnyCancellable?

    init(modelContext: ModelContext, projectService: ProjectService, milestoneService: MilestoneService) {
        self.projectService = projectService
        self.milestoneService = milestoneService
        let center = NotificationCenter.default
        // Filtered to the shared context: a save on any other context does not clean it.
        subscription = center.publisher(for: ModelContext.didSave, object: modelContext)
            .merge(with: center.publisher(for: ModelContext.didSafeRollback, object: modelContext))
            .sink { @Sendable [weak self] _ in
                Task { @MainActor in self?.retryDeferred() }
            }
    }

    private func retryDeferred() {
        projectService.retryDeferredNameReconciliation()
        milestoneService.retryDeferredNameReconciliation()
    }
}

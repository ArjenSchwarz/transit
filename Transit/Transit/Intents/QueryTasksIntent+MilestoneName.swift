import Foundation

extension QueryTasksIntent {
    enum MilestoneNameResolution {
        case unfiltered
        case resolved(Set<UUID>)
        case error(IntentError)
    }

    /// Resolves the optional `milestone` name filter to milestone IDs. Matches in
    /// different projects aggregate (T-292); more than one match inside a single
    /// project is ambiguous. A `projectId` filter narrows the candidates first.
    @MainActor static func resolveMilestoneNameFilter(
        _ filters: QueryFilters,
        milestoneService: MilestoneService
    ) -> MilestoneNameResolution {
        guard filters.milestoneDisplayId == nil, let name = filters.milestone else { return .unfiltered }
        let normalized = MilestoneNamePolicy.normalized(name)
        let projectId = filters.projectId.flatMap(UUID.init)
        let matches: [Milestone]
        do {
            matches = try milestoneService.fetchAllMilestones().filter {
                MilestoneNamePolicy.normalized($0.name) == normalized
                    && (projectId == nil || $0.project?.id == projectId)
            }
        } catch {
            return .error(.internalError(hint: "Failed to fetch milestones: \(error)"))
        }
        if MilestoneNamePolicy.hasSameProjectDuplicate(matches.map { $0.project?.id }) {
            return .error(.ambiguousMilestone(hint: "Multiple milestones named '\(name)' exist in one project"))
        }
        return .resolved(Set(matches.map(\.id)))
    }
}

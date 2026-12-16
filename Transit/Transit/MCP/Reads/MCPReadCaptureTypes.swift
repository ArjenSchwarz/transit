#if os(macOS)
import Foundation

nonisolated enum MCPReadCaptureError: Error, Equatable {
    case incoherentCapture
    case storageFailure
    case serializationFailure
    case projectNotFound
    case ambiguousProject
}

nonisolated enum MCPReadCaptureFence: Sendable {
    case persistentHistory
    /// Tests only: one nonawaiting actor scope, no external store writers.
    case actorOnlyTestFixture
}

/// Canonical encoded PersistentIdentifier; domain UUIDs are not physical identity.
nonisolated struct LocalRecordKey: Hashable, Sendable {
    let encodedIdentifier: Data
}

nonisolated enum ReadCaptureScope: Equatable, Sendable {
    case wholePortfolio
    /// Canonical unique physical project keys. Identity closure cannot expand this scope.
    case projects([LocalRecordKey])
    case selectedQuery
}

nonisolated enum CaptureCompleteness: Sendable {
    case selectedRead
    /// Complete declared scope plus required identity/comment closure.
    case completePortfolio
}

nonisolated struct CapturedReadView: Sendable {
    let completeness: CaptureCompleteness
    let captureScope: ReadCaptureScope
    let metadata: ReadCaptureMetadata
    let createdAt: ContinuousClock.Instant
    let retentionDeadline: ContinuousClock.Instant
    let projects: [ReadProject]
    let tasks: [ReadTask]
    let milestones: [ReadMilestone]
    let comments: [ReadCommentEvidence]
    /// Nil is explicit missing coverage for legacy/provider fixtures, never empty incidence.
    let taskLinkGraph: TaskLinkGraphView?
    /// Nil marks retained legacy/provider coverage; current full captures always supply evidence.
    let consolidationEvidence: ConsolidationSavedEvidence?

    // A capture retains one declared scope and its complete immutable value payload.
    init(completeness: CaptureCompleteness, captureScope: ReadCaptureScope, metadata: ReadCaptureMetadata,
         createdAt: ContinuousClock.Instant, retentionDeadline: ContinuousClock.Instant,
         projects: [ReadProject], tasks: [ReadTask], milestones: [ReadMilestone], comments: [ReadCommentEvidence],
         taskLinkGraph: TaskLinkGraphView? = nil, consolidationEvidence: ConsolidationSavedEvidence? = nil) {
        self.completeness = completeness
        self.captureScope = captureScope
        self.metadata = metadata
        self.createdAt = createdAt
        self.retentionDeadline = retentionDeadline
        self.projects = projects
        self.tasks = tasks
        self.milestones = milestones
        self.comments = comments
        self.taskLinkGraph = taskLinkGraph
        self.consolidationEvidence = consolidationEvidence
    }
}

nonisolated struct ReadProject: Sendable {
    let physicalKey: LocalRecordKey
    let id: UUID
    let name: String
    let projectDescription: String
    let gitRepo: String?
    let colorHex: String
    let taskKeys: [LocalRecordKey]
    let milestoneKeys: [LocalRecordKey]
    let selectedRecordJSON: Data
}

nonisolated struct ReadTask: Sendable {
    let physicalKey: LocalRecordKey
    let id: UUID
    let permanentDisplayId: Int?
    let name: String
    let taskDescription: String?
    let projectKey: LocalRecordKey?
    let milestoneKey: LocalRecordKey?
    let storedProjectID: UUID?
    let storedMilestoneID: UUID?
    let rawStatus: String
    let effectiveStatus: String
    let rawType: String
    let effectiveType: String
    let rawPriority: String
    let effectivePriority: String
    let metadata: [String: String]
    let metadataJSON: String?
    let creationDate: Date
    let lastStatusChangeDate: Date
    let completionDate: Date?
    let commentKeys: [LocalRecordKey]
    let selectedRecordJSON: Data
    /// Authoritative MCPRecordSnapshot.task r1, minted before removing comments.
    let revision: String?
    /// Mandatory alongside revision for selected tasks in completePortfolio; optional for identity closure.
    /// Selected portfolio tasks require complete commentKeys and canonical UUID comment evidence.
    let fullRecordWithoutCommentsJSON: Data?
    /// Output bodies only; may be nil when includeComments is false, even for a portfolio.
    let requestedCommentRecordsJSON: Data?
}

nonisolated struct ReadMilestone: Sendable {
    let physicalKey: LocalRecordKey
    let id: UUID
    let permanentDisplayId: Int?
    let name: String
    let milestoneDescription: String?
    let projectKey: LocalRecordKey?
    let storedProjectID: UUID?
    let rawStatus: String
    let effectiveStatus: String
    let creationDate: Date
    let lastStatusChangeDate: Date
    let completionDate: Date?
    let taskKeys: [LocalRecordKey]
    let selectedRecordJSON: Data
}

nonisolated struct ReadCommentEvidence: Sendable {
    let physicalKey: LocalRecordKey
    let id: UUID
    let taskKey: LocalRecordKey?
    let storedTaskID: UUID?
    let creationDate: Date
    let content: String
    let authorName: String
    let isAgent: Bool
    let selectedRecordJSON: Data
}

nonisolated protocol MCPRetainedViewSource: Sendable {
    func view(for snapshotID: String, now: ContinuousClock.Instant) throws -> CapturedReadView
}

/// Selectors are resolved by the builder inside its fence, never before capture.
nonisolated enum ReadProjectSelector: Sendable {
    case id(UUID)
    case name(String)
}

nonisolated enum ReadTaskCaptureDetail: Sendable {
    /// Preserve the ordinary summary path: no comment fetch unless requested.
    case summary
    /// Canonical revision covers all comments even when output comments are hidden.
    case fullRecord
}

nonisolated enum ReadCaptureSelection: Sendable {
    case projects
    /// Saved catalog counts and milestone summaries, without comment evidence.
    case projectCatalog
    case milestones
    case tasks(detail: ReadTaskCaptureDetail)
    /// Requires completePortfolio and full revision/comment identity evidence.
    case portfolio

    var requiredEntities: (Bool, Bool) {
        switch self {
        case .projects: (false, false)
        case .milestones: (false, true)
        case .projectCatalog, .tasks, .portfolio: (true, true)
        }
    }
}

nonisolated struct ReadProjectIdentity: Sendable {
    let id: UUID
    let name: String
}

nonisolated struct ReadMilestoneIdentity: Sendable {
    let id: UUID
    let permanentDisplayId: Int?
    let name: String
    let storedProjectID: UUID?
    let rawStatus: String
    let milestoneDescription: String?
}

/// Scalar selector input copied inside the saved fence, before canonical serialization.
nonisolated struct ReadTaskSelectionValue: Sendable {
    let physicalKey: LocalRecordKey
    let id: UUID
    let permanentDisplayId: Int?
    let name: String
    let taskDescription: String?
    let storedProjectID: UUID?
    let storedMilestoneID: UUID?
    let rawStatus: String
    let rawType: String
    let effectivePriority: String
}

nonisolated struct ReadMilestoneSelectionValue: Sendable {
    let physicalKey: LocalRecordKey
    let identity: ReadMilestoneIdentity
}

/// The identifiers a task read asks for. A request that carries one may load only the matching
/// rows (see `MCPReadScopedTaskFetch`); body selection still decides what is returned.
nonisolated enum ReadTaskIdentifierScope: Sendable, Equatable {
    case taskIDs(Set<UUID>)
    case displayIDs(Set<Int>)
}

typealias ReadTaskBodySelection =
    @MainActor @Sendable ([ReadTaskSelectionValue]) throws -> Set<LocalRecordKey>
typealias ReadMilestoneBodySelection =
    @MainActor @Sendable ([ReadMilestoneSelectionValue]) throws -> Set<LocalRecordKey>

nonisolated struct ReadCaptureRequest: Sendable {
    let projectSelectors: [ReadProjectSelector]?
    let selection: ReadCaptureSelection
    let completeness: CaptureCompleteness
    /// Output preference only; fullRecord/portfolio still capture canonical comment coverage.
    let includeComments: Bool
    let taskLinkBudget: TaskLinkGraphBudget?
    let taskLinkOptions: TaskLinkQueryOptions?
    let consolidationTarget: ConsolidationCaptureTarget?
    /// Runs inside the fence before dependent entity fetches; no relationship values escape.
    let validateProjects: (@MainActor @Sendable ([ReadProjectIdentity]) throws -> Void)?

    /// Runs after milestone fetch and before task fetch. False means no task values are needed.
    let validateMilestones: (@MainActor @Sendable ([ReadMilestoneIdentity]) throws -> Bool)?

    /// Optional selectedRead body selection; completePortfolio rejects these narrowing hooks.
    let selectTaskBodies: ReadTaskBodySelection?
    let selectMilestoneBodies: ReadMilestoneBodySelection?
    /// Set only for reads by identifier. Project and milestone task lists are empty in such a capture.
    let taskIdentifierScope: ReadTaskIdentifierScope?

    init(projectSelectors: [ReadProjectSelector]?, selection: ReadCaptureSelection,
         completeness: CaptureCompleteness, includeComments: Bool,
         validateProjects: (@MainActor @Sendable ([ReadProjectIdentity]) throws -> Void)? = nil,
         validateMilestones: (@MainActor @Sendable ([ReadMilestoneIdentity]) throws -> Bool)? = nil,
         selectTaskBodies: ReadTaskBodySelection? = nil,
         selectMilestoneBodies: ReadMilestoneBodySelection? = nil,
         taskLinkBudget: TaskLinkGraphBudget? = nil, taskLinkOptions: TaskLinkQueryOptions? = nil,
         consolidationTarget: ConsolidationCaptureTarget? = nil,
         taskIdentifierScope: ReadTaskIdentifierScope? = nil) {
        self.projectSelectors = projectSelectors
        self.selection = selection
        self.completeness = completeness
        self.includeComments = includeComments
        self.taskLinkBudget = taskLinkBudget
        self.taskLinkOptions = taskLinkOptions
        self.consolidationTarget = consolidationTarget
        self.validateProjects = validateProjects
        self.validateMilestones = validateMilestones
        self.selectTaskBodies = selectTaskBodies
        self.selectMilestoneBodies = selectMilestoneBodies
        self.taskIdentifierScope = taskIdentifierScope
    }

    func captureScope(selectedKeys: Set<LocalRecordKey>) -> ReadCaptureScope {
        guard completeness == .completePortfolio else { return .selectedQuery }
        guard projectSelectors != nil else { return .wholePortfolio }
        return .projects(selectedKeys.sorted {
            $0.encodedIdentifier.lexicographicallyPrecedes($1.encodedIdentifier)
        })
    }

    func withTaskLinkBudget(_ budget: TaskLinkGraphBudget) -> ReadCaptureRequest {
        ReadCaptureRequest(projectSelectors: projectSelectors, selection: selection, completeness: completeness,
            includeComments: includeComments, validateProjects: validateProjects,
            validateMilestones: validateMilestones,
            selectTaskBodies: selectTaskBodies, selectMilestoneBodies: selectMilestoneBodies, taskLinkBudget: budget,
            taskLinkOptions: taskLinkOptions, consolidationTarget: consolidationTarget,
            taskIdentifierScope: taskIdentifierScope)
    }
}

/// Local fence evidence only. This is not proof that a particular CloudKit import became visible.
nonisolated struct MCPReadCaptureBoundary: Sendable {
    let historyStoreIdentifier: String?
    let generation: UInt64
    let stablePersistentHistory: Bool
}

/// Synchronous actor entry: implementations must not suspend within the capture fence.
nonisolated protocol MCPReadCaptureSource: Sendable {
    @MainActor func capture(_ request: ReadCaptureRequest) throws -> CapturedReadView
}
#endif

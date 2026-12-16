# Bugfix Report: Reads By Identifier Load The Whole Task Table

**Date:** 2026-12-16
**Status:** Fix implemented; not yet verified in an installed build
**Ticket:** T-2455

## Description of the Issue

Every MCP task read loaded every saved task, even a read of one task by `displayId`. On a store of about 2,600 tasks, a process sample of a single-task `query_tasks` call showed about 71% of the capture inside the unrestricted task fetch and about 22% inside the link graph built over every task. On a busy machine that was enough to miss the 4.85 s read cutoff.

**Reproduction steps:**
1. Build a store with a few hundred tasks.
2. Call `query_tasks` with `displayId`, `displayIds` or `taskIds`.
3. Count the task rows the capture loads: all of them, however many were asked for.

**Impact:** The cost of the most common agent call (a full read of one task, which every write needs first to get the task's revision) grows with the size of the task table instead of with the number of tasks requested.

## Investigation Summary

- **Symptoms examined:** the earlier process sample of a timed-out single-task read; the capture's fetch hooks in tests.
- **Code inspected:** `MCPReadCaptureBuilder`, `MCPReadProjection` selection and batch handling, `TaskLinkService.graph`, `TaskLinkGraph`/`TaskLinkGraphIndex`, `TaskLinkQueryProjection`, `TaskConsolidationSavedCapture`, `MCPReadMembership`, and every caller of the capture.
- **What a read by identifier needs from other tasks:**
  - *Duplicate detection.* A display ID or UUID that matches more than one row must report `AMBIGUOUS_TASK_ID`, so every row with a requested identifier is needed. Other filters must be applied after that count, not in the fetch.
  - *Rows sharing a matched task's UUID.* They stay in the capture as identity-only rows and own part of the task's canonical comments.
  - *Link output.* A task's links, link diagnostics, duplicate path, cycle membership and blocker assessment depend only on link rows and on the tasks at the ends of link rows.
  - *Consolidation history.* History brings in participants that are only known after the link graph is built.
  - *Project and milestone task lists.* Task reads never report them.
- **Not needed:** every other task.

## Discovered Root Cause

The capture had one way to load tasks: an unpredicated `FetchDescriptor<TransitTask>()`. Selection, the link graph, the consolidation evidence and the membership lists were all written against "every task", so nothing could ask for less.

**Defect type:** Performance defect (unbounded fetch for a bounded request).

**Why it occurred:** The capture was designed around whole-portfolio coherence; selected reads reuse that path and narrow the result afterwards in memory.

**Contributing factors:**
- `TaskConsolidationSavedCapture.captureOriginals` fetched every task a second time on each full read, even when no originals were required.
- The link graph is built for summary reads too.

## Resolution for the Issue

A `query_tasks` call by `displayId`, `displayIds` or `taskIds` now loads only the rows it needs. Every other read keeps the whole-table fetch.

**Changes made:**
- `Transit/Transit/MCP/Reads/MCPReadScopedTaskFetch.swift` (new) - decides whether a request can be scoped and loads its rows: every row with a requested identifier, then every row sharing a matched UUID. Other filters still run afterwards in memory, so duplicate detection is unchanged.
- `Transit/Transit/MCP/Reads/MCPReadCaptureTypes.swift`, `Transit/Transit/MCP/MCPTaskQueryRequest.swift`, `Transit/Transit/MCP/Reads/MCPReadService+CaptureRequest.swift` - `ReadCaptureRequest.taskIdentifierScope`, set from the query's selector for `query_tasks` only.
- `Transit/Transit/Services/TaskLinks/TaskLinkService.swift` - `graph(in:scopedTo:)` reads every link and removal row but loads only the tasks that are selected or sit at an end of a link.
- `Transit/Transit/MCP/Reads/MCPReadCaptureBuilder.swift`, `Transit/Transit/MCP/Reads/TaskLinkCaptureIntegration.swift` - use the scoped rows and the scoped graph when the request allows it.
- `Transit/Transit/MCP/Reads/MCPReadMembership.swift` - project and milestone task lists are empty for a scoped read, so they are neither grouped from a partial set nor read from the to-many side (which would bring back the context leak).
- `Transit/Transit/Services/TaskConsolidation/TaskConsolidationSavedCapture.swift` - `hasHistory(naming:)`; `captureOriginals` no longer fetches every task when no originals are required. That second change also removes a whole-table fetch from every full list read.

**A read is scoped only when all of these hold:** it is a `.tasks` selection with `.selectedRead` completeness, carries an identifier scope, has no project selectors and no consolidation target, selects no milestone bodies, and, for a full read, none of the matched tasks is named by a consolidation operation. Otherwise it takes the whole-table path exactly as before.

**Approach rationale:** The whole-table path stays as the reference implementation, and the scoped path is accepted only where its projected output is identical. That keeps the change testable by comparison instead of by re-deriving every invariant.

**Alternatives considered:**
- Skip the link graph for summary reads - saves a little more, but adds a second special case; the scoped graph is already small.
- Add consolidation participants to the scoped graph instead of falling back - possible, but the participants are only known after the graph is built, and consolidated tasks are rare.
- Scope filtered lists (status, type, project, milestone) - deferred: priority has a fallback value, search does not translate exactly to a predicate, and `unfinished` often matches most of the table.
- One reused read context or a cached capture - changes the freshness guarantees of the read path.

## Regression Test

**Test file:** `Transit/TransitTests/MCPScopedTaskFetchTests.swift`

- `singleTaskReadDoesNotLoadTheTaskTable(detail:)`, `batchReadsDoNotLoadTheTaskTable` - a read by identifier never calls the whole-table fetch and loads only a few rows.
- `filteredListStillLoadsTheTaskTable` - list reads are unchanged.
- `identifierReadsMatchTheWholeTableRead` - 94 identifier reads over a store with duplicated display IDs, a duplicated UUID, dependency links and a chain, two- and three-task dependency cycles, duplicate-of and association links, a link to a missing task, comments and a milestone return the same projected output with and without scoping.
- `taskWithConsolidationHistoryFallsBackToTheWholeTable` - a full read of a consolidated task takes the whole-table path and returns the same output.

`Transit/TransitTests/MCPReadCaptureContextReleaseTests.swift` gains three identifier shapes, so the scoped path is also checked for the context leak fixed in `specs/bugfixes/read-context-leak`.

**Run command:** `make test-quick TEST_TARGETS="TransitTests/MCPScopedTaskFetchTests TransitTests/MCPReadCaptureContextReleaseTests"`

## Affected Files

| File | Change |
|------|--------|
| `Transit/Transit/MCP/Reads/MCPReadScopedTaskFetch.swift` | New: scoping decision and row fetch |
| `Transit/Transit/MCP/Reads/MCPReadCaptureBuilder.swift` | Use scoped rows; `scopedTaskFetch` hook (nil disables scoping) |
| `Transit/Transit/MCP/Reads/MCPReadCaptureTypes.swift` | `ReadTaskIdentifierScope`, `taskIdentifierScope`; `MCPReadCaptureError` moved here for the file-length limit |
| `Transit/Transit/MCP/Reads/MCPReadService+CaptureRequest.swift` | Sets the scope; static request builder for tests |
| `Transit/Transit/MCP/MCPTaskQueryRequest.swift` | `identifierScope` |
| `Transit/Transit/MCP/Reads/TaskLinkCaptureIntegration.swift` | Scoped graph for scoped reads |
| `Transit/Transit/MCP/Reads/MCPReadMembership.swift` | Empty task lists for scoped reads |
| `Transit/Transit/Services/TaskLinks/TaskLinkService.swift` | `graph(in:scopedTo:)`, `tasks(withIDs:)` |
| `Transit/Transit/Services/TaskConsolidation/TaskConsolidationSavedCapture.swift` | `hasHistory(naming:)`; skip the originals fetch when none are required |
| `Transit/TransitTests/MCPScopedTaskFetchTests.swift` | New regression tests |
| `Transit/TransitTests/MCPReadCaptureContextReleaseTests.swift` | Three identifier shapes |
| `Transit/TransitTests/MCPReadServiceTests.swift` | Corruption hook also applied to the scoped fetch |
| `docs/agent-notes/mcp-server.md` | Notes on the scoped path |

## Verification

**Automated:**
- [x] Regression tests fail before the fix: with the scoped path switched off, the fetch-count tests failed and the comparison test passed (both sides whole-table).
- [x] Regression tests pass after the fix: 5 tests in `MCPScopedTaskFetchTests`, 14 shapes in `captureReleasesItsContext`.
- [x] The comparison test detects a wrong scoped graph: with link endpoints deliberately left out of the scoped graph it reported 25 mismatches (temporary change, reverted).
- [x] Full macOS suite: 2825 tests, one failure, `MCPReadFailureJournalTests.timeoutEvidenceArrivesWhileMainActorRemainsBlocked`. It passed when rerun on its own (8 tests) and failed the same way once on an unrelated branch the day before, on a machine with a load average above 180; treated as load-sensitive, not caused by this change.
- [x] `make lint`: 0 violations. iOS Simulator build succeeds.

**Measured (Debug build, on-disk store, 2,600 tasks with 30 links and 400 comments, capture plus projection, median of 9):**

| Read of one task by `displayId` | Whole table | Scoped |
|---|---|---|
| Summary | 396 ms | 31 ms |
| Full | 404 ms | 35 ms |

**Manual verification:**
- Not yet verified in an installed build.
- Not established: that this removes the read timeouts. The earlier context-leak fix is now running in the installed app (one live `ModelContext` and 2,616 `TransitTask` objects both before and after twelve reads; live heap 46.9 MB to 47.1 MB), so timeouts need to be watched on that build first.

## Prevention

- A new consumer of task data in the capture must state which tasks it needs. If it needs tasks that an identifier read does not load, either load them in `MCPReadScopedTaskFetch` or exclude that read shape from scoping; `identifierReadsMatchTheWholeTableRead` fails when the two paths disagree.
- Project and milestone task lists are empty in an identifier capture. Code that reports them must not be reachable from `query_tasks`.

## Related

- `specs/bugfixes/read-context-leak/report.md` - the context leak fix this builds on.
- `specs/bugfixes/scoped-comment-fetch/report.md` - the same change for comments.
- Found while testing, not fixed here: a link's `physicalIdentity` in read output is encoded without sorted keys (`TaskLinkService.key`), so its text can differ between two reads of the same store.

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

RESOLUTION_PLACEHOLDER

## Regression Test

**Test file:** `Transit/TransitTests/MCPScopedTaskFetchTests.swift`

- `singleTaskReadDoesNotLoadTheTaskTable(detail:)`, `batchReadsDoNotLoadTheTaskTable` - a read by identifier never calls the whole-table fetch and loads only a few rows.
- `filteredListStillLoadsTheTaskTable` - list reads are unchanged.
- `identifierReadsMatchTheWholeTableRead` - 70 identifier reads over a store with duplicated display IDs, a duplicated UUID, dependency links, a dependency cycle, duplicate-of and association links, a link to a missing task, comments and a milestone return the same projected output with and without scoping.
- `taskWithConsolidationHistoryFallsBackToTheWholeTable` - a full read of a consolidated task takes the whole-table path and returns the same output.

`Transit/TransitTests/MCPReadCaptureContextReleaseTests.swift` gains three identifier shapes, so the scoped path is also checked for the context leak fixed in `specs/bugfixes/read-context-leak`.

**Run command:** `make test-quick TEST_TARGETS="TransitTests/MCPScopedTaskFetchTests TransitTests/MCPReadCaptureContextReleaseTests"`

## Affected Files

AFFECTED_PLACEHOLDER

## Verification

VERIFICATION_PLACEHOLDER

## Prevention

- A new consumer of task data in the capture must state which tasks it needs. If it needs tasks that an identifier read does not load, either load them in `MCPReadScopedTaskFetch` or exclude that read shape from scoping; `identifierReadsMatchTheWholeTableRead` fails when the two paths disagree.
- Project and milestone task lists are empty in an identifier capture. Code that reports them must not be reachable from `query_tasks`.

## Related

- `specs/bugfixes/read-context-leak/report.md` - the context leak fix this builds on.
- `specs/bugfixes/scoped-comment-fetch/report.md` - the same change for comments.
- Found while testing, not fixed here: a link's `physicalIdentity` in read output is encoded without sorted keys (`TaskLinkService.key`), so its text can differ between two reads of the same store.

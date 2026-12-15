# Bugfix Report: MCP Read Context Leak

**Date:** 2026-12-15
**Status:** Fix implemented; not yet verified in an installed build
**Ticket:** T-2455

## Description of the Issue

Every MCP read left its private `ModelContext` alive for the life of the process, together with its own copy of every task. Memory grew with the number of reads.

Observed in the installed app (PID 68448, 48 hours of uptime, read-only inspection):

- Footprint 725 MB, of which 688 MB was small heap allocations.
- 113 `ModelContext` objects and 177,257 `TransitTask` objects for a store of about 2,600 tasks.
- Two further single-task `query_tasks` calls raised the counts to 115 contexts and 182,463 task objects, and grew the heap by 15.1 MB: one context and about 7.5 MB per read.
- Almost all of that memory was swapped out (13 MB resident) on a machine with 237 MB free.

**Reproduction steps:**
1. Build a store with projects, milestones and tasks.
2. Run any task, portfolio, project-catalog or milestone capture through `MCPReadCaptureBuilder`.
3. Keep a weak reference to the capture's context: it is still alive after the capture returns.

**Impact:** Unbounded memory growth in the macOS app while agents use the MCP server. It is the likely reason reads start missing the 4.85 s cutoff after extended uptime on a machine short of memory, but that link is not proven (see Verification).

## Investigation Summary

- **Symptoms examined:** `footprint`, `vmmap -summary`, `heap -s` and `leaks --traceTree` on the installed app; context and task counts before and after two reads.
- **Code inspected:** `MCPReadCaptureBuilder`, `TaskLinkService.graph`, `TaskConsolidationSavedCapture`, `MCPRecordSnapshot`, and every other place that creates a `ModelContext` per call.
- **Hypotheses tested:**
  - *SwiftData never frees a context that fetched models.* Ruled out: a standalone package with the same relationship shape releases its contexts in every read-only variant.
  - *The read context is dropped with unsaved changes.* Ruled out: `hasChanges` is false after a capture, and `rollback()` does not free the context. (A context dropped with unsaved changes does leak, but the read path does not do that.)
  - *Only some read shapes leak.* With a store that has no milestones, full-record reads were released and summary reads were not, because the consolidation step re-fetches all tasks and that happens to release the context. With milestones in the store every observed shape leaks.
  - *One specific access pins the context.* Confirmed by replaying the capture one step at a time (below).

## Discovered Root Cause

A `ModelContext` is never released once both sides of an inverse relationship have been resolved in it. The capture did that on every read:

- `projectValue` read `project.tasks` and `project.milestones`.
- `milestoneValue` and `MCPRecordSnapshot.milestone` read `milestone.tasks`.
- The task and milestone copies read `task.project`, `task.milestone` and `milestone.project`.

Step-by-step replay against Transit's models: reading `project.tasks` alone releases the context; reading `task.project` alone releases it; reading both, in either order, pins it.

**Defect type:** Resource leak (framework retain behaviour triggered by an access pattern).

**Why it occurred:** The capture copies every project's membership lists from the to-many side while also walking the fetched tasks and milestones through their to-one side. Nothing in the code looks wrong; the retention is inside SwiftData.

**Contributing factors:**
- Each read creates a fresh context and loads every task, so one pinned context costs a full copy of the task table.
- Not root-caused inside SwiftData. A standalone package with simplified models of the same shape does not reproduce it, so some detail of Transit's schema or host process matters. The fix does not depend on knowing which.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/MCP/Reads/MCPReadMembership.swift` (new) - builds the project→tasks, project→milestones and milestone→tasks lists from the to-one side of the rows the capture already fetched.
- `Transit/Transit/MCP/Reads/MCPReadCaptureBuilder.swift` - `fetchEntities` builds the membership once per capture; `projectValue` and `milestoneValue` take their lists from it. The to-many side is read only when the corresponding rows were not fetched.
- `Transit/Transit/MCP/Writes/MCPRecordSnapshot.swift` - `milestone(_:taskCount:)` accepts a task count so the capture does not have to read `milestone.tasks`.

**Approach rationale:** The saved relationship is the same fact from either side, so deriving the lists from the fetched rows changes no membership or count and removes the two-sided access. The lists are now in fetch order instead of relationship order; neither order is defined, and the only place it shows is the task list of a single-milestone read. The grouping is complete only because a capture fetches every task and milestone, which a scoped fetch must take into account. It is the smallest change, adds no work to a read, and does not depend on undocumented behaviour.

**Alternatives considered:**
- Re-fetch tasks, milestones and projects at the end of each capture - also releases the context, but made captures about 20% slower in the probe and relies on a side effect of `fetch`.
- One long-lived read context reused by every read - bounds the leak to one context, but changes the fresh-context guarantee the read path and its fence are built on.
- Scope the fetch to the requested tasks - the real performance fix, but it does not remove the leak, and it gains nothing while `project.tasks` still faults in every task. It follows this fix.

## Regression Test

**Test file:** `Transit/TransitTests/MCPReadCaptureContextReleaseTests.swift`
**Test names:** `captureReleasesItsContext(shape:)`, `capturedMembershipMatchesTheSavedRelationships`, `milestoneReadKeepsTaskMembershipWithoutFetchingTasks`

**What it verifies:** For eleven read shapes, the capture's context is released after the capture returns. The two membership tests check that the captured project and milestone lists, and the milestone `taskCount`, still match the saved relationships, both when tasks are fetched and when they are not.

**Run command:** `make test-quick TEST_TARGETS="TransitTests/MCPReadCaptureContextReleaseTests"`

## Affected Files

| File | Change |
|------|--------|
| `Transit/Transit/MCP/Reads/MCPReadMembership.swift` | New: membership lists derived from fetched rows |
| `Transit/Transit/MCP/Reads/MCPReadCaptureBuilder.swift` | Use derived membership; to-many side only as a fallback |
| `Transit/Transit/MCP/Reads/MCPReadCaptureTypes.swift` | `MCPReadCaptureFence` moved here to keep the builder under the file-length limit |
| `Transit/Transit/MCP/Writes/MCPRecordSnapshot.swift` | Optional `taskCount` on the milestone snapshot |
| `Transit/TransitTests/MCPReadCaptureContextReleaseTests.swift` | New regression tests |
| `docs/agent-notes/mcp-server.md` | Gotcha: never resolve both sides of a relationship in a capture |

## Verification

**Automated:**
- [x] Regression test fails before the fix: `captureReleasesItsContext` failed for all 11 shapes on the unfixed code; the two membership tests passed, which pins the pre-fix output.
- [x] Regression test passes after the fix: 3 tests, 11 shape cases.
- [x] Full macOS suite passes: 2793 tests in 382 suites (`make test-quick`).
- [x] `make lint`: 0 violations.
- [x] iOS Simulator build succeeds (`make build-ios`). `MCPRecordSnapshot.swift` is the only changed source file that iOS compiles; the other three are inside `#if os(macOS)`.

**Measured during the investigation (prototype of this change, Debug build, 2,600 tasks, loaded machine):** capture time unchanged — 361 ms before and 367 ms after for a one-task summary read, 500 ms and 455 ms for a one-task full read.

**Manual verification:**
- Not yet verified in an installed build. After installing, run `heap <pid> | grep ModelContext` before and after a batch of MCP reads; the count should not grow with the number of reads.
- Not established: that this leak is what causes the read timeouts. The installed app needs several days of agent use on the new build before that can be judged.

## Prevention

**Recommendations to avoid similar bugs:**
- In a short-lived `ModelContext`, read each relationship from one side only. `captureReleasesItsContext` fails if a capture starts pinning its context again.
- When a new read shape or a new relationship is added to the capture, add it to the `Shape` list in the regression test.
- Other code that creates a context per call and walks relationships from both sides would leak the same way. Checked: backups read the to-one side only, and one `add_comment` write in the installed app did not add a context. Other write tools are unchecked.

## Related

- T-2455 comments dated 2026-12-15 (memory finding and leak investigation).
- `specs/bugfixes/mcp-app-nap-read-timeouts/report.md` - the App Nap fix; it removed the throttling but not the timeouts.
- `specs/bugfixes/scoped-comment-fetch/report.md` - the earlier scoped fetch for comments.

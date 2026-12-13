# Bugfix Report: QueryTasks milestone filter hides storage failures

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

`QueryTasksIntent` with a `milestoneDisplayId` filter returns a successful empty array when `MilestoneService.findByDisplayID` throws an underlying store fetch error.

**Reproduction steps:**
1. Run the JSON App Intent query with a `milestoneDisplayId` filter.
2. Have the milestone fetch throw a store error.
3. The intent returns `[]` instead of `INTERNAL_ERROR`.

**Impact:** Automations cannot distinguish "no milestone matches" from an unreadable store.

## Investigation Summary

- **Code inspected:** `QueryTasksIntent.resolveMilestoneDisplayIdFilter`, `MilestoneService.findByDisplayID`, the `displayId` lookup path in the same intent (fixed for T-1862), and existing `FailingFetcher` test seams.

## Discovered Root Cause

`resolveMilestoneDisplayIdFilter` caught `duplicateDisplayID` explicitly and mapped every other error to `.notFound`, which the caller turns into `[]`. `findByDisplayID` throws `milestoneNotFound` for a genuine no-match but also propagates fetch errors.

**Defect type:** Overbroad catch.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Intents/QueryTasksIntent.swift`: only `MilestoneService.Error.milestoneNotFound` maps to `.notFound`; duplicate handling is unchanged; all other errors return `INTERNAL_ERROR`.
- `Transit/TransitTests/QueryTasksIntentMilestoneTests.swift`: regression test using a throwing `ModelFetching`.

**Alternatives considered:** none needed; this mirrors the T-1862 `displayId` handling and MCP `query_tasks`.

## Regression Test

**Test file:** `Transit/TransitTests/QueryTasksIntentMilestoneTests.swift`
**Test name:** `filterByMilestoneDisplayIdReportsStorageFailure`

**Run command:** `make test-quick TEST_TARGETS=TransitTests/QueryTasksIntentMilestoneTests`

## Affected Files

| File | Change |
|------|--------|
| `Transit/Transit/Intents/QueryTasksIntent.swift` | Narrow the catch |
| `Transit/TransitTests/QueryTasksIntentMilestoneTests.swift` | Regression test |
| `CHANGELOG.md` | Entry |

## Related

- Transit ticket: T-2139 (distinct from T-1146, T-1608, T-1862)

## Verification

- [x] Regression test failed before the fix (`** TEST FAILED **`)
- [x] Regression test passes after the fix (`make test-quick TEST_TARGETS=TransitTests/QueryTasksIntentMilestoneTests`)
- [x] Full `make test-quick` passes
- [x] `make lint`: 0 violations

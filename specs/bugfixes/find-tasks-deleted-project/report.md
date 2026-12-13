# Bugfix Report: Find Tasks Deleted Project

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

`FindTasksIntent.execute()` filtered tasks by the UUID in the selected `ProjectEntity` without checking the project still exists.

**Reproduction steps:**
1. Configure "Transit: Find Tasks" with a project.
2. Delete that project.
3. Run the shortcut. It returned an empty array.

**Impact:** Stale shortcuts silently returned nothing instead of the `PROJECT_NOT_FOUND` required by shortcuts-friendly-intents requirement 7.8.

## Investigation Summary

- **Symptoms examined:** Empty result for a deleted project; still present on this branch.
- **Code inspected:** `FindTasksIntent.swift`, `AddTaskIntent.swift` (already resolves the project), `ProjectService.findProject`.
- **Hypotheses tested:** None needed; the project filter compared `task.project?.id` only.

## Discovered Root Cause

The project filter was a plain UUID comparison; nothing resolved the entity against the store.

**Defect type:** Missing validation.

**Why it occurred:** The stale-entity resolution was added to `AddTaskIntent` but not to Find Tasks.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Intents/Visual/FindTasksIntent.swift` - inject `ProjectService`; resolve the selected project before fetching tasks. Missing maps to `projectNotFound`, storage failure to `storageFailure`.
- Existing test callers updated for the new `projectService` parameter.

**Approach rationale:** Mirrors `AddTaskIntent`.

## Regression Test

**Test file:** `Transit/TransitTests/FindTasksIntentTests.swift`
**Test names:** `executeThrowsProjectNotFoundWhenSelectedProjectWasDeleted`, `executeThrowsStorageFailureWhenProjectLookupFetchFails`

**Run command:** `make test-quick TEST_TARGETS=TransitTests/FindTasksIntentTests`

## Related

Transit ticket T-2238.

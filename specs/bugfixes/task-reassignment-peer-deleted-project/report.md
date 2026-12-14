# Bugfix Report: Task Reassignment Accepts a Peer-Deleted Project

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

`TaskService.changeProject` assigned and saved a project without checking that it still exists. If a peer deleted the target project after the editor loaded it, saving a task edit wrote the relationship to a deleted project.

**Reproduction steps:**
1. Open a task edit and select project B.
2. Delete B from another `ModelContext` or device and save.
3. Save the edit; `TaskEditApplier` only compares the model's UUID with the edited UUID.

**Impact:** The task is pointed at a deleted project. Project relationships use `.nullify`, so the task can end up with misleading or orphaned project state.

## Investigation Summary

- The only caller of `changeProject` is `TaskEditApplier.apply`, used by `TaskEditView` inside `saveOrRollback`. MCP, App Intents and drag and drop do not use it.
- Unlike the sibling T-2343 bug, no unsaved local edit is needed. A plain peer deletion reproduces it, because the editing context keeps its registered copy of the project. Both variants were tested and both failed before the fix.

## Discovered Root Cause

`changeProject` trusted the caller's registered `Project` model. A stale registered object masks a peer-committed deletion, which `CreationProjectValidator` already handles on the creation path (T-2103).

**Defect type:** Missing existence validation at a persistence boundary.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Services/TaskService.swift` - `changeProject` calls `CreationProjectValidator.validate` before reassigning to a different project, throwing `TaskService.Error.projectNotFound`. The throw happens before any mutation, so the edit's `saveOrRollback` discards the whole edit.
- `Transit/TransitTests/TaskEditProjectResolutionTests.swift` - regression tests.

**Behaviour:** `TaskEditView` shows its existing generic "Could not save task. Please try again." message; the editor file is at the 400-line lint limit so the message was not specialised.

## Scope

- The check runs only when the task moves to a different project. An edit that keeps the task's current project does not revalidate it, so a peer deleting the *current* project is not covered here; that is the existing `.nullify` behaviour, not a reassignment.
- The check opens a transient `ModelContext` and runs two fetches per project change. That is fine for a user-initiated edit, the only caller. Revisit it before using `changeProject` in a bulk path.
- Retrying the save cannot succeed until another project is picked, and the generic message does not say so. A specific `projectNotFound` message is a possible follow-up.

## Regression Test

**Test file:** `Transit/TransitTests/TaskEditProjectResolutionTests.swift`
**Test names:** `changedProjectDeletedByPeerFailsWithoutSavingAnyEdits`, `changedProjectDeletedByPeerWithLocalEditFailsWithoutSavingAnyEdits`, `changedProjectToLiveProjectStillSucceeds`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/TaskEditProjectResolutionTests`

## Affected Files

| File | Change |
|------|--------|
| `Transit/Transit/Services/TaskService.swift` | Validate target project |
| `Transit/TransitTests/TaskEditProjectResolutionTests.swift` | Regression tests |

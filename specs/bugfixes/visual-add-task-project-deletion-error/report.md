# Bugfix Report: Visual Add Task Project Deletion Error

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

`AddTaskIntent.execute` reported `TASK_CREATION_FAILED` when the selected project was deleted while `TaskService.createTask` was suspended in display-ID allocation.

**Reproduction steps:**
1. Start `AddTaskIntent.execute` with an existing project and suspend allocation.
2. Delete the project through a peer context.
3. Release allocation.

**Impact:** The established `PROJECT_NOT_FOUND` contract was broken for this race. No task persists.

## Investigation Summary

- `TaskService.createTask` re-validates the project after allocation and throws `TaskService.Error.projectNotFound`.
- JSON `CreateTaskIntent` and MCP already map it; the visual intent only mapped `invalidName`.

## Discovered Root Cause

The catch-all in `AddTaskIntent.execute` mapped the post-allocation `TaskService.Error.projectNotFound` to `taskCreationFailed`.

**Defect type:** Incorrect error classification.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Intents/Visual/AddTaskIntent.swift` - map `TaskService.Error.projectNotFound` to `VisualIntentError.projectNotFound`.
- `Transit/TransitTests/CreationProjectDeletionTests.swift` - allocation-gated visual intent regression.

## Regression Test

**Test file:** `Transit/TransitTests/CreationProjectDeletionTests.swift`
**Test name:** `visualAddTaskReportsProjectDeletionWithEstablishedError`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/CreationProjectDeletionTests`

## Affected Files

- `Transit/Transit/Intents/Visual/AddTaskIntent.swift`
- `Transit/TransitTests/CreationProjectDeletionTests.swift`

## Related

Milestones deleted during allocation are handled separately (T-2343).

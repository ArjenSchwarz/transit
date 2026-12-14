# Bugfix Report: Task Creation Milestone Deleted During Allocation

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

Task creation succeeded against a milestone that a peer context deleted while `DisplayIDAllocator.allocateNextID` was suspended, but only when the live context held an unsaved edit of that milestone. A peer deletion of a clean (unedited) milestone was already rejected with `milestoneNotOpen`.

**Reproduction steps:**
1. Select an open milestone and start task creation through a path that accepts a milestone (Add Task sheet, MCP `create_task`, JSON `CreateTaskIntent`).
2. Suspend display-ID allocation.
3. Edit the milestone in the live context without saving, then delete it from a peer context.
4. Resume allocation.

**Impact:** A task was inserted and saved referencing a deleted milestone instead of being rejected. The window is narrow: it needs an unsaved local milestone edit to coincide with a peer deletion during allocation.

The visual `AddTaskIntent` has no milestone parameter and is not affected.

## Investigation Summary

- `TaskCreationMilestoneValidator` accepted the milestone when either the live fetch or the fresh-context fetch found it.
- `TaskService.applyTaskCreation` re-resolves the milestone from the live context before calling the validator and throws `milestoneNotOpen` when that fetch misses. With a clean milestone the live fetch misses after a peer deletion, so that case never reached the bug.
- A live context with a dirty (pending-edit) milestone still returns the stale registered object, so the live fetch hit and the committed miss was ignored.
- `CreationProjectValidator` already uses the correct fail-closed pattern.

## Discovered Root Cause

The validator built `[live, committed].compactMap` and only failed when both were nil, so a stale live hit masked a committed miss.

**Defect type:** Missing fail-closed check for peer deletion.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Services/TaskCreationMilestoneValidator.swift` - reject locally deleted milestones, a missing live record, and a persisted milestone missing from the committed view. Milestones inserted but not yet saved skip the committed check.
- `Transit/TransitTests/CreationMilestoneDeletionTests.swift` - allocation-gated tests (service clean/dirty, Add Task persist, MCP), plus pending unsaved insert and pending local delete. Only the dirty service case and the pending-delete validator case fail without the fix (`applyTaskCreation` already rejected pending deletes before calling the validator, so that one was not user-visible); the clean, Add Task and MCP cases guard behaviour that already held.

All creation paths that accept a milestone go through `applyTaskCreation`; `TaskService.Error.milestoneNotOpen` surfaces as `MILESTONE_NOT_OPEN` (MCP) and an invalid-input error (JSON intent).

## Regression Test

**Test file:** `Transit/TransitTests/CreationMilestoneDeletionTests.swift`
**Test name:** `taskCreationRejectsMilestoneDeletedDuringAllocation(liveMilestoneDirty: true)`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/CreationMilestoneDeletionTests`

## Affected Files

- `Transit/Transit/Services/TaskCreationMilestoneValidator.swift`
- `Transit/TransitTests/CreationMilestoneDeletionTests.swift`

## Related

T-2037 (milestone closed during creation), T-2128 and T-2349 (out of scope).

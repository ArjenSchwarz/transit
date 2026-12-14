# Bugfix Report: Task Creation Milestone Deleted During Allocation

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

Task creation succeeded against a milestone that a peer context deleted while `DisplayIDAllocator.allocateNextID` was suspended.

**Reproduction steps:**
1. Select an open milestone and start task creation (Add Task, `create_task`, intents).
2. Suspend display-ID allocation.
3. Delete the milestone from a peer context while the live context holds a pending edit of it.
4. Resume allocation.

**Impact:** A task was inserted and saved referencing a deleted milestone instead of being rejected.

## Investigation Summary

- `TaskCreationMilestoneValidator` accepted the milestone when either the live fetch or the fresh-context fetch found it.
- A live context with a dirty (pending-edit) milestone still returns the stale registered object, so a committed miss was ignored.
- `CreationProjectValidator` already uses the correct fail-closed pattern.

## Discovered Root Cause

The validator built `[live, committed].compactMap` and only failed when both were nil, so a stale live hit masked a committed miss.

**Defect type:** Missing fail-closed check for peer deletion.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Services/TaskCreationMilestoneValidator.swift` - reject locally deleted milestones, a missing live record, and a persisted milestone missing from the committed view. Milestones inserted but not yet saved skip the committed check.
- `Transit/TransitTests/CreationMilestoneDeletionTests.swift` - allocation-gated regressions (service clean/dirty, Add Task persist, MCP, pending unsaved insert).

All creation paths go through `applyTaskCreation`; `TaskService.Error.milestoneNotOpen` surfaces as `MILESTONE_NOT_OPEN` (MCP) and an invalid-input error (JSON intent).

## Regression Test

**Test file:** `Transit/TransitTests/CreationMilestoneDeletionTests.swift`
**Test name:** `taskCreationRejectsMilestoneDeletedDuringAllocation(liveMilestoneDirty: true)`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/CreationMilestoneDeletionTests`

## Affected Files

- `Transit/Transit/Services/TaskCreationMilestoneValidator.swift`
- `Transit/TransitTests/CreationMilestoneDeletionTests.swift`

## Related

T-2037 (milestone closed during creation), T-2128 and T-2349 (out of scope).

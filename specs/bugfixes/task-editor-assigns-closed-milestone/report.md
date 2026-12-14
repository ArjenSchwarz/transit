# Bugfix Report: Task Editor Assigns Closed Milestone

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

Task Edit persisted a newly selected milestone even when that milestone had been marked Done or Abandoned (or deleted) between selection and Save.

**Reproduction steps:**
1. Open a task with no milestone and select an open milestone in the editor.
2. Close the milestone elsewhere (another window, MCP, a synced device).
3. Save the edit. The task is attached to the closed milestone.

**Impact:** Active work is newly attached to a closed milestone, changing closed-milestone counts and reports.

## Investigation Summary

- **Code inspected:** `TaskEditApplier.apply`, `MilestoneService.setMilestone`, `TaskCreationMilestoneValidator`, `TaskEditView.save`.
- `TaskEditApplier` calls `setMilestone` for any changed milestone field. `setMilestone` checks project scope only.
- The editor's shared context holds a registered copy of the milestone, so a status change or deletion committed by another context is invisible to the live object.

## Discovered Root Cause

**Defect type:** Missing validation.

The edit-save path had no save-time check of a newly selected milestone's status or existence, unlike task creation (T-2037, T-2343).

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Services/TaskEditMerge.swift` - `TaskEditApplier.apply` runs `TaskCreationMilestoneValidator.validate` before `setMilestone`, only when the milestone field changed and the new value is non-nil. Added `saveFailureMessage(for:)`.
- `Transit/Transit/Views/TaskDetail/TaskEditView.swift` - the save failure alert uses `saveFailureMessage(for:)`.

**Approach rationale:** The creation validator's rules match what the edit path needs (reject pending-deleted, missing, wrong-project and non-open milestones using live and fresh-context state), so it is reused. `MilestoneService.setMilestone` is unchanged, so MCP and App Intent callers are unaffected. An unchanged or cleared milestone never reaches the validator, which keeps T-415 (preserve an already-assigned closed milestone).

**Alternatives considered:**
- Validate inside `MilestoneService.setMilestone` - rejected: it would change behaviour for MCP/App Intent callers.

## Regression Test

**Test file:** `Transit/TransitTests/TaskEditMilestoneRevalidationTests.swift`

Covers closed by a different context (Done and Abandoned), closed locally, deleted by a different context, open selection still saving, unchanged closed milestone preserved, and clearing a closed milestone.

**Run command:** `make test-quick TEST_TARGETS="TransitTests/TaskEditMilestoneRevalidationTests"`

## Related

T-415 (preserve assigned closed milestone), T-2037/T-2343 (creation path validator).

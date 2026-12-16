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
- `Transit/Transit/Services/TaskEditMerge.swift` - `TaskEditApplier.apply` runs `TaskCreationMilestoneValidator.validate` before `setMilestone` when the milestone field changed, the new value is non-nil, and it differs from the milestone the live task already holds. Added `saveFailureMessage(for:)`.
- "Changed" is relative to the editor's baseline. If another writer on the shared context already assigned the same milestone, the edit writes nothing to the milestone field, so it is neither validated nor written.
- `apply` now throws `TaskService.Error.taskNotFound` before any mutation when the task has no model context (it was deleted and saved elsewhere while the editor was open). This covers every edit, not only milestone edits, and `saveFailureMessage(for:)` gives it its own message. Before this guard, assigning a milestone to such a task did not fail, and a fetch in the editor context returned the deleted task again.
- A task without a project was already rejected by `MilestoneService.setMilestone` (`projectRequired`). The new check throws the same error itself; the behaviour is unchanged.
- `Transit/Transit/Views/TaskDetail/TaskEditView.swift` - the save failure alert uses `saveFailureMessage(for:)`.

**Approach rationale:** The creation validator's rules match what the edit path needs (reject pending-deleted, missing, wrong-project and non-open milestones using live and fresh-context state), so it is reused. `MilestoneService.setMilestone` is unchanged, so MCP and App Intent callers are unaffected. An unchanged or cleared milestone never reaches the validator, which keeps T-415 (preserve an already-assigned closed milestone).

**Alternatives considered:**
- Validate inside `MilestoneService.setMilestone` - rejected: it would change behaviour for MCP/App Intent callers.

## Regression Test

**Test file:** `Transit/TransitTests/TaskEditMilestoneRevalidationTests.swift`

`TaskEditMilestoneRevalidationTests` covers closed by a different context (Done and Abandoned), closed locally, deleted by a different context, open selection still saving, unchanged closed milestone preserved, clearing a closed milestone, a selection the task already holds (not revalidated), a closed milestone replacing a different one (rejected), and a project change combined with a milestone of the new project (accepted) or the old project (rejected).

`TaskEditMilestoneRejectionTests` covers the rollback of every edited field after a rejection, a deleted task with a name-only edit and with project and milestone changes (rejected, nothing pending or committed), and the save failure messages. `milestoneForTaskWithoutProjectIsRejected` pins behaviour that existed before this fix.

**Run command:** `make test-quick TEST_TARGETS="TransitTests/TaskEditMilestoneRevalidationTests TransitTests/TaskEditMilestoneRejectionTests"`

## Related

T-415 (preserve assigned closed milestone), T-2037/T-2343 (creation path validator).

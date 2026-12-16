# Bugfix Report: Task Edit Stale Milestone On Project Return

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

In the task editor, switching project A -> B, picking a B milestone, then switching back to A left the B milestone in `selectedMilestone`. The picker no longer offered it, but Save forwarded it and `MilestoneService.setMilestone` rejected it as a project mismatch ("Could not save task").

**Reproduction steps:**
1. Edit a task in project A.
2. Switch to project B and pick a B milestone.
3. Switch back to A and save.

**Impact:** The task could not be saved until the user manually reset the milestone.

## Investigation Summary

- The iOS and macOS project `onChange` handlers cleared the milestone only when `newValue != task.project?.id`.
- A return to the original project therefore skipped the clear.

## Discovered Root Cause

The clear condition compared the new project with the task's original project instead of checking whether the selected milestone belongs to the new project.

**Defect type:** Incorrect guard condition.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Views/TaskDetail/TaskEditView+Milestones.swift` - new `milestoneAfterProjectChange(from:to:current:)`: on a change from a non-nil project it keeps the milestone only when it already belongs to the new project, and clears it otherwise (nil -> project is the initial picker population and keeps the loaded milestone).
- `Transit/Transit/Views/TaskDetail/TaskEditView.swift` - both handlers call it.

**Why not clear on every change:** `adoptLiveValues` ("Use Updated Values") sets `selectedProjectID` and a matching `selectedMilestone` together, and the project `onChange` runs afterwards. When a peer moved the task and gave it a milestone in the new project, an unconditional clear wiped that milestone while the baseline still recorded it, so the next save unset it as if the user had. The old guard skipped this case because the rebased project equals the live `task.project`. `loadTask` (old value `nil`) and the two pickers are the only other writers of `selectedProjectID`; the project-selection recovery view only reads it.
- `Transit/TransitTests/TaskEditViewMilestoneTests.swift` - regression tests.

## Regression Test

**Test file:** `Transit/TransitTests/TaskEditViewMilestoneTests.swift`
**Test names:** `returningToOriginalProjectClearsMilestoneSelectedUnderOtherProject`, `rebaseOntoPeerMovedProjectKeepsThePeerMilestone`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/TaskEditViewMilestoneTests`

## Affected Files

- `Transit/Transit/Views/TaskDetail/TaskEditView.swift`
- `Transit/Transit/Views/TaskDetail/TaskEditView+Milestones.swift`
- `Transit/TransitTests/TaskEditViewMilestoneTests.swift`

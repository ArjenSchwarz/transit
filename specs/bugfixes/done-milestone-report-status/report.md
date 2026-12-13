# Bugfix Report: Done Milestone Report Status

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

Requirement 10.4 of `specs/milestones/requirements.md` says completed milestone entries show display ID, name, status (Done or Abandoned) and task count. Abandoned milestones showed their status; Done milestones did not, in both the in-app report and the Markdown report.

**Reproduction steps:**
1. Mark a milestone Done.
2. Open the in-app report, or run Generate Report, for a range containing it.
3. Observe `M-1 Name 3 tasks` (UI) and `- M-1: Name (3 tasks)` (Markdown) with no `Done` label.

**Impact:** Done and Abandoned could only be told apart by the abandoned styling.

## Investigation Summary

- No decision in `specs/milestones/decision_log.md` or `design.md` leaves Done implicit; design.md section 6.4 shows `(Done)` in the Markdown example.
- Markdown consumers: `GenerateReportIntent` and the report view's copy button, both through `ReportMarkdownFormatter.format`. Only `ReportMarkdownFormatterMilestoneTests` asserts milestone lines.

## Discovered Root Cause

`ReportView.milestoneRow` and `ReportMarkdownFormatter.formatMilestone` only add a status label inside the `isAbandoned` branch; the Done branch has none.

**Defect type:** Missing output.

## Resolution for the Issue

- `Transit/Transit/Reports/ReportMarkdownFormatter.swift` - Done line is now `- M-1: Name (Done, 3 tasks)`.
- `Transit/Transit/Views/Reports/ReportView.swift` - Done row adds `Text("(Done)")` in caption, secondary style, after the name, as for `(Abandoned)`.
- `Transit/TransitTests/ReportMarkdownFormatterMilestoneTests.swift` - Done expectations updated.

The UI change has no automated test and was not seen on screen.

## Regression Test

**Test file:** `Transit/TransitTests/ReportMarkdownFormatterMilestoneTests.swift`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/ReportMarkdownFormatterMilestoneTests`

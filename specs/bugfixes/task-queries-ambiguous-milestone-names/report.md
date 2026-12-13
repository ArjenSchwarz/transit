# Bugfix Report: Task Queries Accept Ambiguous Milestone Names

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

After T-1938, name-addressed milestone operations fail closed when one project holds several normalized-equal milestones. Two task-query paths still returned a successful union.

**Reproduction steps:**
1. Create two milestones named `Beta`/`beta` in one project (as CloudKit sync can).
2. Call the App Intent `query-tasks` with `{"milestone":"beta"}` (with or without `projectId`), or MCP `query_tasks` with `milestone` and no project.
3. Tasks from both milestones are returned.

**Impact:** Callers cannot tell the name is ambiguous and act on a partial or merged set.

## Investigation Summary

- **Code inspected:** `QueryTasksIntent`, `MCPReadProjection.milestoneFilter` (captured read path, also used by the legacy `MCPToolHandler` fallback), `MilestoneService.findByName`.
- **Ticket status on this branch:**
  - App Intent: still affected (compared names directly per task).
  - Unscoped MCP: still affected (ambiguity only checked when a project was given).
  - Scoped MCP: already fixed (`AMBIGUOUS_FILTER`).
  - The ticket's `MCPToolHandler` location is stale; the name matching lives in `MCPReadProjection.swift`.

## Discovered Root Cause

Both paths matched milestone names without grouping matches by project. The MCP check ran only when a project filter was present; the intent never checked.

**Defect type:** Missing validation.

## Resolution for the Issue

**Changes made:**
- `Services/MilestoneNameReconciler.swift` - `MilestoneNamePolicy.hasSameProjectDuplicate` shared helper.
- `MCP/Reads/MCPReadProjection.swift` - reject a same-project duplicate with or without a project filter.
- `Intents/QueryTasksIntent.swift` - resolve matching milestone IDs up front (normalized name, optional `projectId`), return `AMBIGUOUS_MILESTONE` on a same-project duplicate, then filter tasks by ID.

The intent now matches names with `MilestoneNamePolicy.normalized` (trimmed, locale-stable case folding) instead of `localizedCaseInsensitiveCompare`, the same rule MCP and `MilestoneService.findByName` use. Milestones without a project never count as same-project duplicates, matching the reconciler.

Two side effects of resolving milestone IDs up front in the intent: with a `projectId` filter, only milestones that belong to that project are candidates, so a task whose same-named milestone belongs to another project or to none is no longer returned (scoped MCP already behaved this way); and names that differ only by characters the normalization does not fold, such as a zero-width space, no longer match each other.

Cross-project aggregation (T-292) is kept. The display-ID filter (T-2139), project filter validation (T-2077) and status filter are untouched.

## Regression Test

**Test file:** `Transit/TransitTests/TaskQueryAmbiguousMilestoneNameTests.swift`

**What it verifies:** same-project duplicates are rejected on the intent (scoped and unscoped) and MCP (scoped and unscoped); cross-project names still aggregate.

**Run command:** `make test-quick TEST_TARGETS=TransitTests/TaskQueryAmbiguousMilestoneNameTests`

## Prevention

Name-addressed lookups should go through one grouping-by-project check rather than ad hoc name comparison.

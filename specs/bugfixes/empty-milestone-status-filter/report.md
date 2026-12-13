# Bugfix Report: Empty Milestone Status Filter

**Date:** 2026-12-14
**Status:** Fixed
**Transit ticket:** T-2178

## Description of the Issue

MCP `query_milestones` with `status: []` returned no milestones, while omitting `status` returned all. `query_tasks` treats an empty status array as absent.

## Investigation Summary

- `validateEnumFilter` accepts an empty array, so validation passes.
- Both milestone matchers then required the milestone's status to be contained in the (empty) array.
- Affected: `MCPReadProjection.matchesMilestone` (captured read path used in production; shared by the full query, the `displayId` validation hook and body selection) and `MCPToolHandler.milestoneMatches` (legacy path, full query and `displayId` lookup).

## Root Cause

Neither matcher guarded the array filter with `!isEmpty`, so an empty inclusion list rejected every milestone.

## Resolution

Added an `!isEmpty` guard in both matchers.

**Files changed:**
- `Transit/Transit/MCP/Reads/MCPReadProjection+Catalog.swift`
- `Transit/Transit/MCP/MCPToolHandler.swift`

## Regression Tests

`Transit/TransitTests/MilestoneEmptyStatusFilterTests.swift` compares results with and without `status: []` for: no other filter, `displayId`, `project`, `search`, and all three combined, on the legacy handler and the captured projection. Both tests failed before the fix (5 assertion failures each).

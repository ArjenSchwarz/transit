# Bugfix Report: Milestone Project Filter Lookup Errors

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

T-2077 reported that milestone query surfaces skip project lookup errors: a nonexistent `projectId` returned `[]`, `QueryMilestonesIntent` collapsed storage failures to `[]`, and MCP `resolveProjectFilter` returned early for `projectId` before rejecting a non-string `project`.

**Impact:** Low. Only the malformed-input case below remained.

## Investigation Summary

Each claim was checked against this branch for the App Intent and MCP `query_milestones`, for full and displayId queries.

| Claim | Status on this branch |
|---|---|
| Nonexistent projectId returns `[]` (MCP legacy, Intent) | Already fixed (T-1824); covered by `QueryMilestonesProjectIDResolutionTests` |
| Intent collapses storage failure to `[]` (name and displayId branches) | Already fixed (T-1657/T-1824) |
| Non-string `project` accepted when `projectId` present, legacy `MCPToolHandler.resolveProjectFilter` | Still present |
| Same on the captured read path (`MCPReadProjection.milestones` and the `MCPReadService` capture validation, both passed `validateIgnoredName: false`) | Still present |
| Captured path reports not-found with code `INVALID_INPUT` | True, but identical to captured `query_tasks`; the message and error are correct, so left unchanged |

Production serves `query_milestones` through the captured read path (`MCPBoundedReadDispatcher` -> `MCPReadService`); the legacy handler is the fallback and the path used by most unit tests, so both were fixed. The Intent already validated `project` shape before resolving.

## Discovered Root Cause

**Defect type:** Missing validation (ordering).

`projectId` precedence returned before the `project` shape check on the legacy handler, and the captured path explicitly disabled the shape check (`validateIgnoredName`) for milestones.

## Resolution for the Issue

- `Transit/Transit/MCP/MCPToolHandler.swift` - `resolveProjectFilter` parses `projectId`, then validates `project` shape, then resolves via `ProjectService`.
- `Transit/Transit/MCP/Reads/MCPReadProjection+ProjectSelector.swift`, `MCPReadProjection.swift`, `MCPReadProjection+Catalog.swift`, `MCPReadService+CaptureRequest.swift` - removed the `validateIgnoredName` switch; `project` shape is always validated.

Status filter and milestone name matching are untouched (T-2178, T-2069).

## Regression Test

**Test file:** `Transit/TransitTests/MilestoneProjectFilterShapeTests.swift`

Covers legacy MCP handler, captured read path and App Intent, each for full and displayId queries. The legacy and captured tests failed before the fix; the Intent test already passed.

**Run command:** `make test-quick TEST_TARGETS=TransitTests/MilestoneProjectFilterShapeTests`

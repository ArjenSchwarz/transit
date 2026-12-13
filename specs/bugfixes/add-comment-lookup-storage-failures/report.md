# Bugfix Report: Add Comment Lookup Storage Failures

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

`AddCommentIntent.execute` resolved the task with `TaskService.resolveTask(from:)` and mapped every error other than `duplicateDisplayID` to `VisualIntentError.taskNotFound`. A SwiftData fetch failure was therefore reported as `TASK_NOT_FOUND`.

**Reproduction steps:**
1. Build a `TaskService` with a `ModelFetching` implementation that throws.
2. Run `AddCommentIntent.execute` with a display ID or UUID.
3. Observe `TASK_NOT_FOUND` instead of an internal storage error.

**Impact:** A retryable storage failure looked like a stale or wrong identifier. No mutation occurs.

## Investigation Summary

- The ticket also named `MCPToolHandler.resolveTaskArgument` and `MCPToolHandler.resolveMilestone`. Neither exists any more. MCP writes go through `MCPWriteCommand`, whose milestone lookups map unmatched errors to `INTERNAL_ERROR` (`Failed to find milestone` / `Failed to look up milestone`). The MCP half is already fixed and was left alone.
- `TaskService.resolveTask(from:)` throws only `taskNotFound` and `duplicateDisplayID` for lookup outcomes; everything else is a fetch failure.

## Discovered Root Cause

The catch-all `catch` in `AddCommentIntent.execute` treated every unexpected lookup error as not-found.

**Defect type:** Incorrect error classification.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Intents/AddCommentIntent.swift` - `taskNotFound` maps to `TASK_NOT_FOUND`; any other error maps to `VisualIntentError.storageFailure` (`INTERNAL_ERROR`).
- `Transit/TransitTests/AddCommentIntentTests.swift` - failing-fetch regression for display ID and UUID identifiers.

## Regression Test

**Test file:** `Transit/TransitTests/AddCommentIntentTests.swift`
**Test name:** `lookupStorageFailureIsInternalErrorNotTaskNotFound`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/AddCommentIntentTests`

## Affected Files

| File | Change |
|------|--------|
| `Transit/Transit/Intents/AddCommentIntent.swift` | Classify lookup errors |
| `Transit/TransitTests/AddCommentIntentTests.swift` | Regression test |

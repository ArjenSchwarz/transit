# Bugfix Report: Task Detail Fetch Failures

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

`TaskDetailWindowView` (macOS) resolved its task with `try? TaskLinkNavigationResolver.resolve(...)`. Any SwiftData fetch failure became `nil`, so the view rendered "Task Not Found" for a task that may still exist.

**Impact:** A retryable storage failure looked like a deleted task, with no recovery path.

## Investigation Summary

- Still present on main: the `try?` is at `TaskDetailWindowView.swift` (line numbers in the ticket are stale).
- `TaskLinkNavigationResolver.resolve` already returns `nil` for missing/ambiguous/unsaved/pending-delete and throws only for fetch failures. The other two callers (`TaskLinksSection`, `TaskConsolidationHistorySection`) already use `try`.

## Discovered Root Cause

`try?` collapses "fetch threw" and "fetch returned nothing" into the same `nil`. **Defect type:** swallowed error.

## Resolution for the Issue

`TaskDetailResolution.resolve` returns `.found`, `.notFound` (successful empty lookup) or `.failed` (lookup threw). `TaskDetailWindowView` renders a "Couldn't Load Task" `ContentUnavailableView` with a Retry button for `.failed`; Retry bumps a `@State` counter that the computed `resolution` reads, so the lookup re-runs. The user-facing text does not include the raw error; the error is logged with `Logger` (category `TaskDetail`). The new state was not viewed on screen.

**Files:** `Transit/Transit/Views/TaskDetail/TaskDetailResolution.swift`, `TaskDetailWindowView.swift`, `CHANGELOG.md`.

## Regression Test

**Test file:** `Transit/TransitTests/TaskDetailResolutionTests.swift`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/TaskDetailResolutionTests`

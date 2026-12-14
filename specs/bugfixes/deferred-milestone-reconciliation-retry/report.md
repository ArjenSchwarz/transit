# Bugfix Report: Deferred Milestone Reconciliation Retry

**Date:** 2026-12-14
**Status:** Fixed (T-2179)

## Description of the Issue

`MilestoneNameReconciler.reconcile()` returns 0 when the shared `ModelContext` has unsaved changes. The only post-sync trigger, `onChange(of: milestoneNameFingerprint)` in `ScenePhaseModifier`, fires once per fingerprint change. When an import landed during another editor's dirty state, nothing retried after that edit saved.

**Reproduction steps:**
1. Import duplicate milestone names while the shared context has an unrelated unsaved edit.
2. Reconciliation defers.
3. Save the edit with no lifecycle event. The duplicates stay.

**Impact:** Name-addressed MCP/App Intent operations stay ambiguous until an unrelated trigger. Projects had the same gap.

## Discovered Root Cause

The deferral was not recorded anywhere, and the retry trigger depended on a fingerprint that does not change when the blocking edit saves.

**Defect type:** Missing retry for deferred work.

## Resolution for the Issue

**Changes made:**
- `MilestoneService` / `ProjectService`: `reconcileDuplicateNames()` sets `isNameReconciliationDeferred` (context still dirty after the pass means it deferred); new `retryDeferredNameReconciliation()` re-runs only when set.
- `ScenePhaseModifier`: `onReceive(ModelContext.didSave)` calls both retry methods.

**Approach rationale:** Smallest mechanism, testable without a view, event-driven (no polling), and never saves another editor's changes. Retry is a no-op unless a pass was deferred, so its own save cannot loop.

**Alternatives considered:**
- Isolated `ModelContext` for reconciliation - changes save/merge semantics; heavier.

**Known limit:** A cancel/rollback posts no `didSave`, so that case still waits for the next lifecycle or name-change trigger.

## Regression Test

**Test file:** `Transit/TransitTests/DeferredNameReconciliationRetryTests.swift`

**Run command:** `make test-quick TEST_TARGETS=TransitTests/DeferredNameReconciliationRetryTests`

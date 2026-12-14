# Bugfix Report: Deferred Milestone Reconciliation Retry

**Date:** 2026-12-14
**Status:** Fixed (T-2179)

## Description of the Issue

`MilestoneNameReconciler.reconcile()` returns 0 when the shared `ModelContext` has unsaved changes. The only post-sync trigger, `onChange(of: milestoneNameFingerprint)` in `ScenePhaseModifier`, fires once per fingerprint change. When an import landed while another workflow had unsaved changes, nothing retried after those changes were saved or discarded.

**Reproduction steps:**
1. Import duplicate milestone names while the shared context has an unrelated unsaved edit.
2. Reconciliation defers.
3. Save or roll back the edit with no lifecycle event. The duplicates stay.

**Impact:** Name-addressed MCP/App Intent operations stay ambiguous until an unrelated trigger. Projects had the same gap.

## Discovered Root Cause

The deferral was not recorded anywhere, and the retry trigger depended on a fingerprint that does not change when the blocking edit saves or is discarded.

**Defect type:** Missing retry for deferred work.

## Resolution for the Issue

**Changes made:**
- `MilestoneService` / `ProjectService`: `reconcileDuplicateNames()` records `isNameReconciliationDeferred` (context still dirty after the pass means it deferred). The flag is cleared before each pass. `retryDeferredNameReconciliation()` re-runs only when it is set.
- `DeferredNameReconciliationRetrier` (new, owned by `TransitApp`): subscribes to `ModelContext.didSave` and `ModelContext.didSafeRollback` for the shared context only, and calls both retries on the next main-actor turn.
- `ModelContext.safeRollback()`: posts `didSafeRollback`, because SwiftData posts nothing for a rollback.
- `ScenePhaseModifier`: no longer subscribes to `didSave`. The first version of this fix did that from the view, which could not be tested, was not filtered to the shared context, and ran the retry inside the saving call.

**Approach rationale:** Event-driven, no polling. The retry runs the normal reconciler, which defers whenever the context is dirty, so it cannot commit another workflow's changes. If the context is dirty again when the retry runs, the flag stays set and the next save or rollback retries.

**No loop:** a pass clears the flag before it runs, so the notification from its own save, or from the rollback of its own failed save, finds nothing to retry. A pass that throws is not retried by this mechanism; it waits for the next lifecycle or name-change trigger, as before.

**Alternatives considered:**
- Isolated `ModelContext` for reconciliation - changes save/merge semantics; heavier.
- Calling the retry from each service save path - many call sites, and the MCP and view paths save the context directly.

## Trigger Evidence

Established with real saves on macOS 27.2.1 (`DeferredNameReconciliationTriggerTests`):
- `ModelContext.didSave` is posted synchronously inside `save()`, on the saving thread, with the context as `object` and `hasChanges` already false. Same result for an in-memory store, an on-disk store, `ModelContext(container)` and `container.mainContext` (one-off probe, not kept).
- A save with nothing to save posts no `didSave`. `rollback()` posts nothing.
- Inserting then deleting an unsaved model, or setting a property back to its old value, leaves `hasChanges` true. Those paths stay dirty until the next save or rollback, which then triggers the retry.

## Discard Paths

View editors (`TaskEditView`, `ProjectEditView`, `MilestoneEditView`, `AddTaskSheet`) keep draft state and cancel with `dismiss()`. They only touch the shared context inside `saveOrRollback`, so a cancel leaves nothing to discard. Every discard on the shared context goes through `ModelContext.safeRollback()`: `saveOrRollback` (both variants), `TaskService.updateStatus` failure, `TaskService.rollback()` (used by `UpdateTaskIntent`), and three sites in `MCPWriteCoordinator`. One post inside `safeRollback()` covers them all.

## Known Limits

- A raw `rollback()` on the shared context would not trigger the retry. There is none today: the two raw calls (`SyncManager.beat`, `DatabaseBackupService`) use their own contexts.
- A pass that throws (maintenance gate, failed save) waits for the next lifecycle or name-change trigger.
- Not verified: iOS (the focused suites run on macOS). Autosave is on in normal production use (it is disabled at launch and re-enabled after migration verification); a standalone probe on macOS showed an autosave on `mainContext` posts `didSave` like an explicit save, but no kept test covers autosave or the on-disk `mainContext`.

## Regression Test

**Test files:**
- `Transit/TransitTests/DeferredNameReconciliationRetryTests.swift` - the service flag and retry.
- `Transit/TransitTests/DeferredNameReconciliationTriggerTests.swift` - the notifications and the retrier, using real saves and rollbacks.

**Run command:** `make test-quick TEST_TARGETS="TransitTests/DeferredNameReconciliationRetryTests TransitTests/DeferredNameReconciliationTriggerTests"`

# Bugfix Report: Milestone reconciliation skipped when sync is off (T-2068)

## Summary
`MilestoneService.promoteProvisionalMilestones()` returned at the `isCloudSyncActive` guard before the purely local `reconcileDuplicateNames()`. With sync off, duplicate milestone names left from an earlier sync-active session were never repaired on launch/foreground, so name-addressed operations kept returning `AMBIGUOUS_MILESTONE`.

## Root Cause
The sync guard was placed at the top of the method and gated both display-ID promotion (needs the counter) and name reconciliation (local only). `ScenePhaseModifier`'s milestone fingerprint `onChange` does not fire for the initial query value, so no other launch path reconciled.

## Fix
Moved the `isCloudSyncActive` guard after the reconcile step (still inside the single-flight guard). Sync-off now repairs names and returns before any allocator or counter access.

## Regression Test
`MilestoneSyncOffReconciliationTests.promoteProvisionalMilestones_withSyncOff_reconcilesNamesOnly` (`Transit/TransitTests/MilestoneSyncOffReconciliationTests.swift`): duplicate names reconciled with the older milestone keeping its name, provisional IDs untouched, counter store never accessed. Failed before the fix, passes after.

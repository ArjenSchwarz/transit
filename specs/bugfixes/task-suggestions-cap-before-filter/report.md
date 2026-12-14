# Bugfix Report: Task Suggestions Cap Before Filter

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

`TaskEntityQuery.suggestedEntities` and `TaskCreationResultQuery.suggestedEntities` sorted tasks, took the newest 10, and only then converted them. Conversion skips tasks whose `project` relationship is nil.

**Reproduction steps:**
1. Create 12 tasks, with the 4 newest having no project and 8 older ones valid.
2. Call either `suggestedEntities`.
3. Before the fix, 4 results came back (or none if the 10 newest were all invalid) instead of the 8 valid tasks.

**Impact:** During a partial CloudKit import, the Shortcuts task pickers could show a short or empty list although valid tasks existed.

## Investigation Summary

- **Code inspected:** both query types, `TaskEntity.from`, `TaskCreationResult.from`, `FindTasksIntent` (convert-then-cap, not affected), `ProjectEntityQuery` (no cap, not affected).
- **Callers:** `suggestedEntities` is only called by the entity query wrappers and tests.

## Discovered Root Cause

The 10-item cap was applied before the validity filter (`prefix(10)` then `try?` conversion), so invalid newest tasks consumed suggestion slots.

**Defect type:** Ordering error (cap before filter).

## Resolution for the Issue

Both queries now walk the sorted tasks, convert each, and stop once 10 valid entities are collected. The fetch API is unchanged, so conversion work stays bounded to the tasks inspected.

**Files changed:**
- `Transit/Transit/Intents/Shared/Entities/TaskEntityQuery.swift`
- `Transit/Transit/Intents/Shared/Results/TaskCreationResult.swift`

## Regression Test

`suggestedEntitiesSkipsNewestTasksMissingProjectBeforeCapping` in `TaskEntityQueryTests` and `TaskCreationResultTests`.

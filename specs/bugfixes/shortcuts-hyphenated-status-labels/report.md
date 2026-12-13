# Bugfix Report: Shortcuts Hyphenated Status Labels

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

`TaskEntity.displayRepresentation` and `TaskCreationResult.displayRepresentation` rendered the raw status string with `String.capitalized`, so `in-progress` showed as "In-Progress" and `ready-for-review` as "Ready-For-Review" in Shortcuts, instead of "In Progress" / "Ready for Review".

**Reproduction steps:**
1. Build a `TaskEntity` or `TaskCreationResult` with status `in-progress`.
2. Read `displayRepresentation.subtitle`.
3. Observe "In-Progress".

**Impact:** Cosmetic; inconsistent labels on the Shortcuts surface.

## Investigation Summary

- **Code inspected:** `TaskEntity.swift`, `TaskCreationResult.swift`, `TaskStatus.swift`, `TaskStatusAppEnum.swift`, and all `.capitalized` uses.
- **Machine-value use:** the `status` property on both entities stays the raw string (returned as data); only the subtitle text is derived from it.

## Discovered Root Cause

`.capitalized` keeps hyphens and capitalises every word. `TaskStatus.displayName` already holds the canonical labels but was not used here.

**Defect type:** Logic error (duplicated, divergent formatting)

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Models/TaskStatus.swift` - add `TaskStatus.displayName(forRawValue:)`: canonical `displayName` for known values; hyphens to spaces plus capitalisation for unknown values.
- `TaskEntity.swift`, `TaskCreationResult.swift` - use it for the subtitle.

**Approach rationale:** One source of truth (`displayName`), no second copy of label strings.

**Alternatives considered:**
- Only replacing hyphens before `.capitalized` - still yields "Ready For Review".

## Regression Test

**Test files:** `TaskEntityTests.swift`, `TaskCreationResultTests.swift`
**Tests:** `displayRepresentationUsesCanonicalStatusLabels`, `displayRepresentationFallsBackForUnknownStatus`

**Run command:** `make test-quick TEST_TARGETS=TransitTests/TaskEntityTests`

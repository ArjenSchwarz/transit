# Bugfix Report: Display ID Maintenance Fetch Failures

**Date:** 2026-12-14
**Status:** Fixed
**Ticket:** T-1769

## Description of the Issue

`DisplayIDRecordLookup` (`task(id:)`, `milestone(id:)`, `storedTaskDisplayId(id:)`, `storedMilestoneDisplayId(id:)`) used `try?` and returned optionals. A SwiftData fetch error became `nil`, which `DisplayIDMaintenanceService` reported as `stale-id` ("Task not found", "Milestone not found" or "Display ID changed since scan"). Operators were told the record changed or vanished when storage was the problem.

## Investigation Summary

- The ticket named four helpers in `DisplayIDMaintenanceService`; they have since moved to `DisplayIDRecordLookup.swift`, and all four still swallowed errors. `taskIsStillProvisional` / `milestoneIsStillProvisional` (T-2020), the used-ID snapshots (T-1621) and the scan/run-level fetches were already fixed or already surfaced errors. `DisplayIDAllocator.swift:220` has a separate `try?` outside this ticket.
- Consumers of `FailureCode`: `DataMaintenanceView` prints `code.rawValue`, the MCP tool and App Intent encode the result envelope; none switch on the code. The code list is documented only in `specs/duplicate-displayid-cleanup`.

## Resolution

- The four lookup helpers now throw; nil means "record not found".
- The service maps a throw to a new group failure code `fetch-failed` (message "Could not read record from storage: ..."), at all three read points per loser (live fetch, pre-allocation probe, post-allocation probe). No write, allocation result use or audit comment follows a failed read. Per-group isolation is unchanged (run continues with next group).
- A new code was needed: `allocation-failed`, `save-failed` and `counter-advance-failed` all describe other operations. Spec requirements 2.7 and 8.3a and the design error table were updated.
- `DisplayIDRecordLookup` accepts optional `liveFetcher` / `probeFetcher` and the service an optional `lookup:` for tests.

## Regression Tests

`Transit/TransitTests/DisplayIDMaintenanceFetchFailureTests.swift`: task and milestone, for live fetch failure, pre-allocation probe failure and post-allocation probe failure; each asserts `fetch-failed`, no reassignment, unchanged stored ID and (tasks) no audit comment.

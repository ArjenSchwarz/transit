# Bugfix Report: MCP Port Bind Retry

**Date:** 2026-12-14
**Status:** Fixed

## Description of the Issue

When MCP failed to bind its configured port (for example because another process held it), Settings showed the red `MCPServer.startError` but offered no way to retry. The only triggers were the enable toggle and `.onChange(of: mcpSettings.port)`.

**Reproduction steps:**
1. Enable MCP and change to an occupied valid port.
2. Wait for the red bind error, then free the port.
3. Transit stays stopped; nothing retries the configured port.

**Impact:** A transient port conflict left MCP offline until the user toggled MCP or changed the port away and back.

## Investigation Summary

- **Code inspected:** `SettingsView.swift` (MCP section), `MCPPortChangeCoordinator.swift`, `MCPServer.swift` lifecycle reconciliation, existing port-change and heartbeat lifecycle tests.
- **Finding:** `MCPServer.start(port:)` on the same port after a failed bind already relaunches the listener (covered by a new test that passes before the fix). The server was never the problem.

## Discovered Root Cause

Settings had no action that called `start(port:)` again. Additionally, `MCPPortChangeState` records `lastEnqueuedPort` before the asynchronous bind result is known, and the applier returns `Void`, so the coordinator cannot mark a failed value retryable.

**Defect type:** Missing recovery path.

## Resolution for the Issue

**Changes made:**
- `MCPPortChangeCoordinator.swift`: `MCPPortChangeState.showsRetry(isEnabled:startError:configuredPort:)` and `MCPPortChangeCoordinator.retryCommittedPort(_:apply:)`, which clears the duplicate marker, re-enqueues the port and applies it immediately.
- `SettingsView.swift`: `Button("Retry")` in the Status row next to the error text, shown only while MCP is enabled, `startError` is non-nil and the configured port is valid.
- `MCPSettings.swift`: `isValidPort` is now `nonisolated` so the visibility rule can reuse it. Validation itself is unchanged.

**Approach rationale:** Smallest change. Duplicate successful commits remain suppressed (the retry re-records the port as the latest commit). Repeated presses are safe: `start(port:)` joins an identical request, and the error clears at launch so the button hides. Retry is hidden for an invalid-port error (`MCPSettings.isValidPort` fails for the configured port), because re-submitting the same value can only fail again. Retry reads `mcpSettings.port`, which the port field updates only on Return or focus loss, so it uses the last committed port rather than text still being typed.

**Alternatives considered:**
- Feeding bind outcomes back into the coordinator - larger change to the applier contract.
- Automatic retry/backoff - out of scope.

## Regression Test

**Test file:** `Transit/TransitTests/MCPPortChangeCoordinatorTests.swift`
**Tests:** `retryResubmitsPortAfterFailedCommitButSuccessfulDuplicatesStaySuppressed`, `retryIsOfferedOnlyWhileEnabledWithAStartError`, `retryIsHiddenWhileConfiguredPortIsInvalid`, `retryIsOfferedForAnyValidConfiguredPort`, `invalidPortErrorDoesNotOfferRetry`, `startOnSamePortSucceedsAfterOccupantReleasesIt`, `retryThroughCoordinatorStartsListenerOnFreedPort` (live, ephemeral ports).

**Run command:** `make test-quick TEST_TARGETS=TransitTests/MCPPortChangeCoordinatorTests` and `.../MCPPortChangeLiveTests`

## Affected Files

| File | Change |
|------|--------|
| `Transit/Transit/MCP/MCPPortChangeCoordinator.swift` | Retry decision and retry method |
| `Transit/Transit/MCP/MCPSettings.swift` | `isValidPort` made `nonisolated` |
| `Transit/Transit/Views/Settings/SettingsView.swift` | Retry button |
| `Transit/TransitTests/MCPPortChangeCoordinatorTests.swift` | Tests and socket helpers |

## Verification

The button itself was not seen on screen; only the decision logic and retry path are tested.

## Related

- Transit T-2203; T-2006 (heartbeat follows the listener, so a successful retry starts it automatically)

# Bugfix Report: Sync Heartbeat Survives MCP Startup Failure

**Date:** 2026-12-14
**Status:** Fixed (T-2006, duplicate T-1767)

## Description of the Issue

The 60-second sync heartbeat kept writing to SwiftData although the MCP server never became reachable or later stopped.

**Reproduction steps:**
1. Enable MCP with an invalid port (70000) or a port already in use.
2. Launch Transit or toggle MCP in Settings.
3. `MCPServer` records `startError`, but `isHeartbeatRunning` stays true.

A port change in Settings that failed to bind (T-1767) left an already-running heartbeat in place.

**Impact:** Periodic database and CloudKit writes with no MCP endpoint to justify them, contrary to `specs/sync-heartbeat/plan.md`.

## Investigation Summary

- `TransitApp.startMCPServerIfEnabled` and the Settings toggle called `startHeartbeat` right after requesting a start, independent of the result.
- `MCPServer.isRunning` is `activeServer != nil`, set at launch before the socket binds. Bind failures arrive later through `listenerDidExit`, which had no way to notify anyone.
- The port-change path only restarted the server and never touched the heartbeat.

## Discovered Root Cause

The heartbeat lifecycle was driven by request-time call sites instead of the listener's actual state, and the server exposed no bound/not-bound signal.

**Defect type:** Missing state coordination.

## Resolution for the Issue

`MCPServer` gains `isListening` and `onListeningChange`. It becomes true from Hummingbird's `onServerRunning` (generation-fenced) and false on listener exit or teardown. `SyncManager.followMCPServer` maps this to `startHeartbeat`/`stopHeartbeat`, wired once in `TransitApp.init`. The two call sites no longer start or stop the heartbeat. The backup-maintenance `stopHeartbeat()` is unchanged; because the server stops asynchronously there, `followMCPServer` also refuses to start the heartbeat once `DatabaseMaintenanceGate` requires a restart, so a listener that binds after a database replacement cannot bring it back.

Not changed: retry behaviour, port-change behaviour (T-2203), heartbeat interval and contents.

## Regression Test

**Test file:** `Transit/TransitTests/MCPHeartbeatLifecycleTests.swift`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/MCPHeartbeatLifecycleTests`

Covers invalid port, bind failure on an occupied port, failed restart to an occupied port and to an invalid port after the heartbeat was running, successful start/stop, a successful port change, and a listener that binds after a database replacement (the heartbeat stays stopped). The Settings view and `startMCPServerIfEnabled` are not driven directly; they no longer touch the heartbeat.

## Affected Files

| File | Change |
|------|--------|
| `Transit/Transit/MCP/MCPServer.swift` | `isListening`, `onListeningChange`, bind report |
| `Transit/Transit/MCP/SyncManager+MCPServer.swift` | `followMCPServer` |
| `Transit/Transit/TransitApp.swift` | wire once, drop start call |
| `Transit/Transit/Views/Settings/SettingsView.swift` | drop start/stop calls and unused `modelContext` |
| `Transit/TransitTests/MCPHeartbeatLifecycleTests.swift` | regression tests |

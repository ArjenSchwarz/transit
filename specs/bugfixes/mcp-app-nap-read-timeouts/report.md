# Bugfix Report: MCP reads time out while Transit is App Napped

**Date:** 2026-12-12 (investigation), 2026-12-13 (fix). All dates and times are local (AEDT, UTC+11).
**Status:** Fixed; verified against an installed build on 2026-12-13
**Ticket:** T-2455

## Description of the Issue

MCP read tools (`query_tasks`, `get_projects`, `query_project_summaries`) return `READ_TIMEOUT` on every call, including a single-task `displayId` lookup and `readPolicy: cached`. HTTP responses that should arrive at the five-second budget took 13–18 seconds.

**Reproduction steps:**
1. Leave Transit running with the MCP server enabled, not frontmost and with no user interaction, until macOS App Naps it (all threads drop to priority 4).
2. Have other work running on the machine (here: load average 440–600 on 10 cores, six booted simulators).
3. Call any covered MCP read. Observe `READ_TIMEOUT` with `phase=capture` or `phase=validation`, `reason=deadline`, `physicalCount=1`.

**Impact:** Agents cannot read from Transit at all while the app sits in the background, which is its normal state when used as an MCP server. The ticket for this very bug could not be fetched.

## Investigation Summary

All evidence was gathered read-only on 2026-12-12 between 23:23 and 23:35 against the installed app (PID 47983, installed and launched 23:13:26). The app was not restarted, focused or reconfigured.

- **Symptoms examined:**
  - Eight consecutive reads failed with `READ_TIMEOUT` (budget 5000 ms, `refreshOutcome: unavailable`).
  - The read failure journal (added in #259) holds 64 records: 19 timeouts on 12 Dec at process uptimes from 43 s to 650,480 s; earlier days (7–11 Dec) at 3–7 days uptime. `physicalCount` is 1 throughout, so read slots were not saturated. Phases are `capture`, `queue` and `validation` (waiting for the MainActor).
  - A 7-second process sample during one read shows the main thread inside `MCPReadCaptureBuilder.capture` for about 3.75 s of wall time: about 2.7 s in the unrestricted `FetchDescriptor<TransitTask>()` fetch and about 0.85 s in `TaskLinkService.graph`.
- **Code inspected:** `MCPReadCaptureBuilder.swift`, `MCPReadService.swift`, `MCPReadService+CaptureRequest.swift`, `TaskLinkCaptureIntegration.swift`, `MCPServer.swift` lifecycle, and the two earlier T-2455 reports.
- **Hypotheses tested:**
  - *The store is too large for a whole-store task fetch.* Ruled out as the cause. The store has 2,608 tasks and 5,617 comments; a full scan of the task table from a separate process takes 4–6 ms. The same work inside Transit took about 2.7 s.
  - *The machine is CPU-starved.* Ruled out for normal-priority work: a fixed CPU job ran in 0.26 s wall for 0.24 s CPU despite the load average.
  - *The Transit process is throttled.* Confirmed. Every Transit thread runs at priority 4 (`ps -M`), the background-throttled band. Finder, Safari, Chrome and the frontmost terminal run at 46–47; Xcode, also idle in the background, is at 4. Running the identical CPU job in that band (`taskpolicy -b`) took 18.6 s and 29.9 s instead of 0.26 s (70–115× slower). The identical task-table scan took 128 ms instead of 4 ms (32× slower).

## Discovered Root Cause

Transit runs a local server inside a GUI app but never tells macOS it has work that must stay responsive in the background. When the app is idle and not frontmost, macOS App Naps it: all threads, including the MainActor and the NIO event loops, drop to the background-throttled scheduling and I/O tier. On a busy machine that tier gets a small fraction of CPU time, so a read that takes roughly 0.3 s when the app is active cannot finish inside the 4.85 s cutoff.

**Defect type:** Missing platform integration (no App Nap opt-out for background request serving).

**Why it occurred:**
1. Why do reads time out? The capture on the MainActor does not finish within 4.85 s.
2. Why not? The capture's wall time is 10× or more its normal cost; raw data access is fast (4–6 ms scan).
3. Why is it that slow? Every thread in the process is scheduled at priority 4 with throttled I/O.
4. Why priority 4? macOS has App Napped the process: it is not frontmost, has no user activity, and holds no activity assertion.
5. Why no assertion? Nothing in the app calls `ProcessInfo.beginActivity`; the code has no App Nap handling. The MCP server was added to an app whose lifecycle assumed foreground use.

This also explains the earlier observations: reads measured 0.25–0.39 s on a freshly launched (recently active) process, the first timeout on 14 Oct came at 53 minutes uptime with 0.0% CPU, and failures appeared to correlate with long uptime. Uptime was a proxy for "left in the background".

**Contributing factors:**
- Machine load. With an idle machine a napped process still gets CPU and reads mostly succeed; the failure needs both nap and competing load.
- Every selected read still materializes all tasks and builds the whole link graph on the MainActor (#260 scoped only comments). This is not the cause — it costs milliseconds to a few hundred milliseconds at normal priority — but it is what the throttled process spends its budget on.
- Abandoned captures keep running on the MainActor until their next checkpoint, so one slow read delays the next (the `validation`-phase timeouts and 13–18 s responses).

**Not established:** the App Nap state was inferred from thread priorities and the absence of any activity assertion, not read from an App Nap API. The decisive check is that reads succeed once the app holds an activity assertion (or is brought frontmost) under the same machine load.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/MCP/MCPServerBackgroundActivity.swift` - new injectable wrapper around `ProcessInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason:)` and `endActivity`.
- `Transit/Transit/MCP/MCPServer.swift` - begin the activity in `launchServer`, end it after graceful shutdown in `tearDownCurrentServer` and in `listenerDidExit` (covers a failed bind). At most one token is held.

**Approach rationale:** the activity opts the process out of App Nap for exactly as long as it is serving requests, without preventing system sleep. Disabling the MCP server in Settings releases it. The user approved the approach on 2026-12-13, after the investigation was presented and before the fix was implemented.

**Trade-off:** while the MCP server is enabled, Transit is never napped, so its timers are not coalesced and sudden/automatic termination is disabled. The app is otherwise idle, so the energy cost is small.

**Alternatives considered:**
- Per-request activity — lower idle energy cost, but the request is accepted and queued by already-throttled threads, and the token churns on every call. More moving parts for little gain.
- Scope the whole-store task fetch and link graph — worthwhile headroom, but a throttled process is 70–115× slower, so it would not make reads reliable on its own.
- Raise the five-second budget — hides the problem; a napped process took 13–18 s just to deliver the timeout response.
- `NSAppSleepDisabled` user default — a machine-local setting, not shipped with the app.

## Regression Test

**Test file:** `Transit/TransitTests/MCPServerBackgroundActivityTests.swift` (extension of `MCPServerLifecycleTests`)
**Test names:** `listenerHoldsBackgroundActivityUntilStopped`, `restartHoldsExactlyOneBackgroundActivity`, `failedBindReleasesBackgroundActivity`, `invalidPortTakesNoBackgroundActivity`

**What it verifies:** exactly one activity is held while a listener is active (including across a repeated start and a restart), and none after stop, after a failed bind, or for an invalid port. Before the fix the first three failed because the server never began an activity.

**Run command:** `make test-quick TEST_TARGETS=TransitTests/MCPServerLifecycleTests`

The tests use a recording fake. They prove the listener lifecycle drives the activity correctly; they cannot prove macOS stops napping the app. That needs the manual check below.

## Affected Files

| File | Change |
|------|--------|
| `Transit/Transit/MCP/MCPServerBackgroundActivity.swift` | New activity wrapper |
| `Transit/Transit/MCP/MCPServer.swift` | Hold the activity for the listener's lifetime |
| `Transit/TransitTests/MCPServerBackgroundActivityTests.swift` | Regression tests |
| `docs/agent-notes/mcp-server.md` | App Nap gotcha and diagnostic hint |
| `CHANGELOG.md` | Fixed entry |

## Verification

**Automated:**
- [x] Regression tests pass: three of the four failed before the fix (red at commit c36e1819) and all four pass after it.
- [ ] Full test suite passes: `make test-quick` ran 2,477 tests: 2,476 passed and one failed, `MCPPortfolioModernAcceptanceTests.discoverySchemasAndStatelessValidationRejectBeforeCapture`. The same test fails on unmodified `origin/main` (b37fcfec), so it is inherited and not addressed here. iOS and UI suites were not run; the change is macOS-only and has no UI.
- [x] Linters/validators pass (`make lint`).

**Manual verification (2026-12-13, installed build from 937d3a91, PID 68448, launched 23:03:12):**
- [x] Thread priorities stay out of the priority-4 band. After four minutes with Transit not frontmost (load average 88 on 10 cores), three `ps -M -p <pid>` samples five seconds apart each showed all 15 threads at priority 20. The old build sat at priority 4 when idle in the background. An earlier sample 45 seconds after leaving the foreground showed 46, 31 and 20.
- [x] Reads return within budget: `query_tasks` for one task took 0.30–0.32 s with Transit frontmost and 0.50 s after four minutes in the background at load average 88.
- [x] No new records in `MCPReadFailures.json` since the new build launched (last written 2026-12-12 23:51).

Limits of this check: whether Transit's window was covered during the background sample was not recorded, and the old build was not re-measured on the same day under the same load.

The originally listed `pmset -g assertions` check was wrong and has been dropped. `.userInitiatedAllowingIdleSystemSleep` creates no power assertion, so it never appears there. A standalone probe confirmed this: the same option shows nothing in `pmset`, while plain `.userInitiated` shows `PreventUserIdleSystemSleep`.

## Prevention

- An app that serves requests while in the background needs an explicit activity assertion. Recorded in `docs/agent-notes/mcp-server.md`.
- When a timeout has `physicalCount=1` and a healthy store, check process scheduling priority before optimising queries.

## Related

- `specs/bugfixes/read-timeout-diagnostics/report.md` (#259) — the journal that made this diagnosis possible.
- `specs/bugfixes/scoped-comment-fetch/report.md` (#260) — reduced capture work; did not address throttling.

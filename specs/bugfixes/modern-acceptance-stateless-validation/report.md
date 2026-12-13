# Bugfix Report: Modern acceptance test expects metadata-free requests to be rejected

**Date:** 2026-12-13 (local, AEDT)
**Status:** Fixed
**Ticket:** T-2623

## Description of the Issue

`MCPPortfolioModernAcceptanceTests.discoverySchemasAndStatelessValidationRejectBeforeCapture` failed on `main` in `make test-quick`. Three expectations failed (`MCPPortfolioModernAcceptanceTests.swift:53`, `:55` and `:56`): one of the six requests the test expects the transport to reject returned HTTP 200 with a result instead of HTTP 400 with a JSON-RPC error.

**Reproduction steps:**
1. Check out `main` at b37fcfec or later.
2. Run `make test-quick TEST_TARGETS=TransitTests/MCPPortfolioModernAcceptanceTests`.
3. The first test fails with three issues.

**Impact:** No product impact. The full macOS unit run was red on `main`, which hides new failures and makes every later change report an inherited failure.

## Investigation Summary

- The failing case was `missing`: a `tools/call` request with no `_meta` object and empty arguments, expected to fail with `-32602`.
- Before #263 (b37fcfec) the validator rejected any request without `_meta` ("Required per-request metadata is missing"). #263 deliberately relaxed that so clients such as Codex, which omit per-request metadata, are accepted with empty capabilities. `specs/mcp-client-compatibility/implementation.md` records the decision.
- With `_meta` absent the request now passes transport validation and reaches the tool, which refuses the empty arguments with a tool-level error result. No capture happens: the test's `fetchCount == 0` and snapshot-accounting assertions still passed in the failing run.
- #263 updated the matching unit test (`MCPModernProtocolTests.absentMetadataFieldsUseConservativeDefaults`) but not this acceptance test. Its recorded verification ran only focused suites, so the stale expectation was not seen.
- Not bisected. The cause was established by reading the #263 diff and confirmed by the fix: replacing only this case makes the test pass.

## Discovered Root Cause

The test encoded the pre-#263 contract. The server behaviour is the intended one; the test expectation was out of date.

**Defect type:** Stale test expectation after an intentional contract change.

**Why it occurred:**
1. The test failed because a metadata-free request was accepted.
2. It was accepted because #263 made per-request metadata optional.
3. The test still expected a rejection because #263 did not update it.
4. That was missed because #263's verification ran focused suites, not the full unit run.

## Resolution for the Issue

**Changes made:**
- `Transit/TransitTests/MCPPortfolioModernAcceptanceTests.swift`: the `-32602` rejection case now sends metadata that is present but malformed (a non-string protocol version), which the validator still rejects. A new assertion covers the metadata-free request: HTTP 200, no JSON-RPC error, a tool result with `isError == true`, and still no capture.

**Approach rationale:** the test's purpose is that invalid requests never reach capture. Both the strict path (supplied metadata is validated) and the relaxed path (absent metadata is accepted, invalid arguments are refused by the tool) are now asserted, so the test documents the current contract instead of only dropping the stale case.

**Alternatives considered:**
- **Restore the `_meta` requirement:** rejected. It would undo #263 and break Codex compatibility, which the user asked for.
- **Delete the stale case:** rejected. It would leave the metadata-free path unasserted in the acceptance test.

## Regression Test

**Test file:** `Transit/TransitTests/MCPPortfolioModernAcceptanceTests.swift`
**Test name:** `discoverySchemasAndStatelessValidationRejectBeforeCapture`

**What it verifies:** malformed supplied metadata is rejected with `-32602`; a metadata-free call with invalid arguments is accepted by the transport, refused by the tool, and captures nothing.

**Run command:** `make test-quick TEST_TARGETS=TransitTests/MCPPortfolioModernAcceptanceTests`

## Affected Files

| File | Change |
|------|--------|
| `Transit/TransitTests/MCPPortfolioModernAcceptanceTests.swift` | Update the stale case; assert the metadata-free path |
| `CHANGELOG.md` | Fixed entry |

## Verification

**Automated:**
- [x] The test failed before the change (three issues on `main`) and passes after it.
- [x] Full macOS unit suite passes (`make test-quick`): exit 0, "Test Succeeded", no failures. That run predates moving the new cases into two helper functions for the lint length rule; the acceptance suite was rerun after that move and passes.
- [x] Linters pass (`make lint`).

iOS and UI suites were not run; only a macOS-only test file changed.

## Prevention

- After changing request validation, run the full unit suite, not only the suites named in the change. Acceptance tests in other files can encode the same contract.

## Related

- `specs/mcp-client-compatibility/implementation.md` (#263) — the contract change this test had not caught up with.
- `specs/bugfixes/mcp-app-nap-read-timeouts/report.md` (T-2455) — where the failure was first noticed.

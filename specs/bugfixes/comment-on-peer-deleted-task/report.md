# Bugfix Report: Comment On Peer-Deleted Task

**Date:** 2026-12-14
**Status:** Fixed
**Ticket:** T-2360

## Description of the Issue

`CommentService.addComment` accepted a stale registered `TransitTask` after another `ModelContext` (e.g. a CloudKit peer deletion) had deleted and committed it. The save succeeded, but the task's cascade delete removed the new comment. Callers (task detail view, MCP, intents) saw success and the UI cleared the draft.

**Reproduction steps:**
1. Insert and save a task in the live context.
2. Delete and save that task from a peer context.
3. Call `addComment` with the live context's stale task object.
4. A fresh context has 0 tasks and 0 comments; no error was thrown.

**Impact:** Silent loss of user/agent comments.

## Investigation Summary

- **Code inspected:** `CommentService.resolveTask`, `CreationProjectValidator`, callers of `addComment` (`TaskService.updateStatus`, `CommentsSection`, MCP write command, intents, display ID maintenance).
- **Hypotheses tested:** only the `registeredModel` fast path is affected; the fetch fallback already throws `taskNotFound`.

## Discovered Root Cause

`resolveTask` returns any registered model immediately without checking that the task still exists in committed storage.

**Defect type:** Missing validation.

## Resolution for the Issue

**Changes made:**
- `Transit/Transit/Services/CommentTaskValidator.swift` - new validator, same approach as `CreationProjectValidator`: reject tasks pending deletion in the live context, accept pending inserts, otherwise require the task in a fresh committed context.
- `Transit/Transit/Services/CommentService.swift` - validate the registered task, throwing `taskNotFound`.
- `Transit/TransitTests/CommentServiceTests.swift` - two-context regression test.

**Approach rationale:** Unsaved inserted tasks are absent from committed storage but remain commentable, so they are accepted via `insertedModelsArray`.

## Regression Test

`CommentServiceTests.addComment_rejectsTaskDeletedByPeerContext` failed before the fix and passes after.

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
- `Transit/TransitTests/CommentServiceTests.swift` - two-context regression test, plus one test per validator branch.

**Approach rationale:** Unsaved inserted tasks are absent from committed storage but remain commentable, so they are accepted via `insertedModelsArray`.

## Regression Test

`CommentServiceTests.addComment_rejectsTaskDeletedByPeerContext` failed before the fix and passes after.

The other validator branches are covered in the same suite:
- `addComment_rejectsTaskPendingDeletionInLiveContext` - a delete pending in the live context is rejected. Removing the `deletedModelsArray` check makes this test fail.
- `addComment_acceptsTaskInsertedButNotYetSaved` - an unsaved task still accepts a comment and both are saved together.
- `addComment_acceptsCommittedRegisteredTask` - a saved, registered task still accepts a comment.

## Caller Behaviour

`taskNotFound` is now reachable from the registered-task path, so each caller of `addComment` was checked:

| Caller | Result |
|---|---|
| `TaskService.updateStatus` | The transition is applied in memory before the comment. The existing `catch` rolls the context back and rethrows, so no status change is left pending. Covered by `TaskServiceStatusCommentFailureTests.commentOnPeerDeletedTaskDiscardsStatusChange`. |
| `CommentsSection` (task detail) | Shows "Failed to add comment." and keeps the draft, which is only cleared on success. |
| MCP `add_comment`, `update_task_status`, `mutate_tasks` | Unchanged by this fix: MCP commits run in a fresh owned `ModelContext` and look the task up there first, so a peer-deleted task already produced `TASK_NOT_FOUND` before the new check is reached. If the check did throw, `MCPWriteFailure.from` maps the error to `TASK_NOT_FOUND` and the coordinator rolls back, so a status change is not saved without its comment. |
| `AddCommentIntent` | The task lookup that precedes `addComment` already misses the deleted task, so the intent reports `VisualIntentError.taskNotFound`. Covered by `AddCommentIntentTests.performTaskDeletedByPeerContextThrowsTaskNotFound`. |
| `DisplayIDMaintenanceService` audit comment | The committed-storage probe before the ID write reports a deleted task as a stale ID first. A comment failure after that is returned as a `commentWarning`, as before. |

## Known Limits

- The existence check and the save are not atomic. A peer deletion that is committed between them still removes the comment. The window is one synchronous main-actor call for the default save, and longer when the caller owns the save (`save: nil`).
- Only comment creation is covered. A status-only update, or any other edit, on a peer-deleted task is unchanged by this fix.

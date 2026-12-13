# Bugfix Report: Create Task Whitespace Name

**Date:** 2026-12-14
**Status:** Already fixed; regression coverage added

## Description of the Issue

T-2083 reported that MCP `create_task` with `name: "   "` returned a generic `Task creation failed: invalidName` instead of a field-specific invalid-input error. The ticket pointed at `MCPToolHandler.handleCreateTask` and `requiredString`.

## Investigation Summary

- Neither `handleCreateTask` nor `requiredString` exists any more. The MCP write path was rewritten.
- The current path is `MCPWriteCommand.prepare` -> `TaskService.prepareTaskCreation` -> `MCPWriteFailure.from`. `prepareTaskCreation` trims the name and throws `TaskService.Error.invalidName`; `MCPWriteFailure.from` maps it to `INVALID_INPUT` with the message "Task name cannot be empty.".
- A whitespace-only name through the real `MCPToolHandler` entry point already returned `INVALID_INPUT` for `create_task`, `create_milestone`, `create_project` and `update_task`, and created or changed nothing.

## Resolution

The defect was already fixed by the write-path rewrite. This change only adds regression coverage and no production code changed.

## Regression Test

**Test file:** `Transit/TransitTests/MCPWhitespaceNameTests.swift`
**Run command:** `make test-quick TEST_TARGETS=TransitTests/MCPWhitespaceNameTests`

## Affected Files

| File | Change |
|------|--------|
| `Transit/TransitTests/MCPWhitespaceNameTests.swift` | New regression suite |

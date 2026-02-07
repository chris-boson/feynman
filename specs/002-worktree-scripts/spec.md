# Feature Specification: Git Worktree Scripts & VS Code Tasks

**Feature Branch**: `002-worktree-scripts`
**Created**: 2026-02-07
**Status**: Draft
**Input**: User description: "Under the scripts folder you find two scripts from another repository that help creating and removing git worktrees. Can you adapt it to this project and also add the commands to vscode tasks.json"

## User Scenarios & Testing _(mandatory)_

### User Story 1 - Create Worktree for Parallel Development (Priority: P1)

As a developer working on a feature, I want to create a git worktree so that I can work on multiple branches simultaneously without switching or stashing changes.

**Why this priority**: This is the core functionality that enables parallel development workflows. Without creating worktrees, the feature has no value.

**Independent Test**: Can be fully tested by running the create script with a branch name and verifying a worktree is created with the branch checked out in VS Code's workspace.

**Acceptance Scenarios**:

1. **Given** I am in the repository root, **When** I run the create worktree script with a branch name that exists, **Then** a new worktree is created in `.worktrees/<branch-name>` and the branch is checked out there
2. **Given** I am in the repository root, **When** I run the create worktree script with a branch name that does not exist, **Then** a new branch is created from the current branch and a worktree is created for it
3. **Given** a worktree was created, **When** I open VS Code, **Then** the new worktree folder appears in the workspace configuration

---

### User Story 2 - Remove Worktree When Done (Priority: P2)

As a developer who has finished working on a feature branch, I want to remove the worktree so that I can clean up disk space and keep my workspace organized.

**Why this priority**: Cleanup is essential for long-term usability but requires worktree creation to exist first.

**Independent Test**: Can be fully tested by running the remove script on an existing worktree and verifying the worktree directory is removed and VS Code workspace is updated.

**Acceptance Scenarios**:

1. **Given** a worktree exists for a branch, **When** I run the remove worktree script with that branch name, **Then** the worktree is removed from disk and the folder is removed from the VS Code workspace
2. **Given** I have multiple worktrees, **When** I run the remove script without arguments, **Then** I am shown a list of available worktrees to select from
3. **Given** I remove a worktree, **When** prompted about branch deletion, **Then** I can choose to keep or delete the associated branch

---

### User Story 3 - Execute Scripts via VS Code Tasks (Priority: P3)

As a developer using VS Code, I want to run the worktree scripts from the VS Code task runner so that I can create and remove worktrees without leaving the IDE.

**Why this priority**: IDE integration improves developer experience but is an enhancement over command-line usage.

**Independent Test**: Can be fully tested by opening VS Code's "Run Task" command and verifying the worktree tasks appear and execute correctly.

**Acceptance Scenarios**:

1. **Given** I am in VS Code, **When** I open the task runner (Ctrl+Shift+P, "Tasks: Run Task"), **Then** I see "Create Worktree" and "Remove Worktree" as available tasks
2. **Given** I select "Create Worktree" task, **When** prompted, **Then** I can enter a branch name and the script executes
3. **Given** I select "Remove Worktree" task, **When** executed, **Then** the script runs in interactive mode allowing worktree selection

---

### Edge Cases

- **Branch already checked out**: If requested branch matches current branch, switch main repo to main/master first, then create worktree; otherwise create directly from current branch
- **Worktree directory exists**: Abort with error message and suggest removal command
- **jq not installed**: Abort with error message and provide installation instructions
- **Workspace file missing/malformed**: Abort with error (create script) or warn and skip workspace update (remove script)
- **Worktree doesn't exist**: Abort with error message when attempting removal

## Requirements _(mandatory)_

### Functional Requirements

- **FR-001**: System MUST create worktrees in the `.worktrees/` directory within the repository root
- **FR-002**: System MUST update the `feynman.code-workspace` file when creating a worktree
- **FR-003**: System MUST update the `feynman.code-workspace` file when removing a worktree
- **FR-004**: System MUST create a new branch from the current branch if the specified branch does not exist
- **FR-005**: System MUST validate prerequisites (git repository, jq installed, workspace file exists) before operations
- **FR-006**: System MUST provide colored output for success, warning, and error messages
- **FR-007**: System MUST clean up partially created worktrees if an error occurs during creation
- **FR-008**: System MUST support interactive worktree selection in the remove script
- **FR-009**: System MUST prompt user before deleting a branch when removing a worktree
- **FR-010**: VS Code tasks MUST be configured in `.vscode/tasks.json` for both scripts
- **FR-011**: VS Code tasks MUST prompt user for input where required (e.g., branch name)

### Key Entities

- **Worktree**: A separate working directory linked to the same git repository, allowing parallel branch work
- **Workspace Configuration**: The VS Code `.code-workspace` file that defines folders visible in the IDE
- **VS Code Task**: An automated command defined in `tasks.json` that can be executed from the IDE

## Clarifications

### Session 2026-02-07

- Q: When the branch is already checked out in the main repository, what should the create worktree script do? → A: If the requested branch name matches the current branch, switch to main/master first, then create the worktree. Otherwise, create the worktree directly from the current branch.

## Assumptions

- The repository uses the workspace file `feynman.code-workspace` at the repository root
- The `jq` command-line tool is available for JSON manipulation
- Developers use VS Code as their primary IDE
- The `.worktrees/` directory pattern is acceptable for storing worktrees (vs sibling directories)
- The workspace file path structure will be relative paths from the workspace file location

## Success Criteria _(mandatory)_

### Measurable Outcomes

- **SC-001**: Developers can create a new worktree in under 30 seconds using the script
- **SC-002**: Developers can remove a worktree in under 15 seconds using the script
- **SC-003**: VS Code automatically shows new worktree folders after workspace reload
- **SC-004**: 100% of script operations provide clear success or error feedback
- **SC-005**: All VS Code tasks are discoverable via the standard "Tasks: Run Task" command

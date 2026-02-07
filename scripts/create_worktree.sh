#!/usr/bin/env bash

# =============================================================================
# Git Worktree Setup Automation
# =============================================================================
#
# Description:
#   Automates the creation of git worktrees for parallel feature development.
#   Creates a new worktree, updates VS Code workspace configuration, and
#   initializes spec-kit (preserving the constitution).
#
# Usage:
#   ./scripts/create_worktree.sh <branch-name>
#
# Arguments:
#   <branch-name>  Required. Branch to create worktree from (must exist locally or remotely)
#
# Examples:
#   ./scripts/create_worktree.sh fix-login-bug
#   ./scripts/create_worktree.sh 005-new-feature
#
# Exit Codes:
#   0   Success
#   64  Prerequisites failed (not in git repo, branch doesn't exist, missing jq)
#   65  Validation failed (worktree already exists)
#   66  Git operation error
#   67  File operation error
#
# =============================================================================

set -euo pipefail

# Exit codes
readonly EXIT_SUCCESS=0
readonly EXIT_PREREQ_FAIL=64
readonly EXIT_VALIDATION_FAIL=65
readonly EXIT_GIT_ERROR=66
readonly EXIT_FILE_ERROR=67

# Color output functions
error() {
  echo -e "\033[0;31mError: $*\033[0m" >&2
}

success() {
  echo -e "\033[0;32m✓ $*\033[0m"
}

warning() {
  echo -e "\033[0;33mWarning: $*\033[0m"
}

info() {
  echo "$*"
}

# Cleanup trap function
cleanup() {
  local exit_code=$?
  if [ $exit_code -ne 0 ]; then
    error "Operation failed, cleaning up..."

    # Remove created worktree if it exists
    if [ -n "${WORKTREE_PATH:-}" ] && [ -d "$WORKTREE_PATH" ]; then
      git worktree remove "$WORKTREE_PATH" 2>/dev/null || true
      info "Removed incomplete worktree: $WORKTREE_PATH"
    fi
  fi
}

trap cleanup EXIT

# Prerequisite validation function
validate_prerequisites() {
  local branch_name="$1"
  local repo_root="$2"
  local workspace_file="$3"

  # Check if jq is installed
  if ! command -v jq >/dev/null 2>&1; then
    error "jq is required but not installed"
    info "Install with: sudo apt-get install jq (Ubuntu/Debian) or brew install jq (macOS)"
    exit "$EXIT_PREREQ_FAIL"
  fi

  # Check if we're in a git repository
  if ! git rev-parse --git-dir >/dev/null 2>&1; then
    error "Not in a git repository"
    exit "$EXIT_PREREQ_FAIL"
  fi

  # Check if workspace file exists
  if [ ! -f "$workspace_file" ]; then
    error "Workspace file not found: $workspace_file"
    exit "$EXIT_PREREQ_FAIL"
  fi

  success "Prerequisites validated"
}

# Branch existence validation and creation
validate_or_create_branch() {
  local branch_name="$1"

  # Check if branch exists locally
  if git rev-parse --verify "$branch_name" >/dev/null 2>&1; then
    success "Branch '$branch_name' found locally"
    return 0
  fi

  # Check if branch exists remotely
  if git rev-parse --verify "origin/$branch_name" >/dev/null 2>&1; then
    success "Branch '$branch_name' found on remote"
    return 0
  fi

  # Branch doesn't exist, create it from current branch
  info "Branch '$branch_name' does not exist, creating from current branch..."
  if git branch "$branch_name" 2>&1; then
    success "Created new branch '$branch_name'"
    return 0
  else
    error "Failed to create branch '$branch_name'"
    exit "$EXIT_GIT_ERROR"
  fi
}

# Path determination logic
determine_worktree_path() {
  local branch_name="$1"
  local git_root="$2"

  # Create worktree inside git root to persist across container rebuilds
  echo "${git_root}/.worktrees/${branch_name}"
}

# Main script execution
main() {
  # Parse arguments
  if [ $# -lt 1 ]; then
    error "Usage: $0 <branch-name>"
    info "Example: $0 fix-login-bug"
    exit "$EXIT_PREREQ_FAIL"
  fi

  local BRANCH_NAME="$1"

  # Get the git repository root
  local GIT_ROOT
  GIT_ROOT=$(git rev-parse --show-toplevel)

  local WORKSPACE_FILE="${GIT_ROOT}/feynman.code-workspace"

  # Validate prerequisites
  info "Validating prerequisites..."
  validate_prerequisites "$BRANCH_NAME" "$GIT_ROOT" "$WORKSPACE_FILE"

  # Validate or create branch
  info "Checking branch existence..."
  validate_or_create_branch "$BRANCH_NAME"

  # Check if the branch is already checked out somewhere
  local CURRENT_BRANCH
  CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD)

  if [ "$CURRENT_BRANCH" = "$BRANCH_NAME" ]; then
    warning "Branch '$BRANCH_NAME' is currently checked out, switching to main..."
    if ! git checkout main 2>&1; then
      error "Failed to checkout main branch"
      exit "$EXIT_GIT_ERROR"
    fi
    success "Switched to main"
  fi

  # Check if branch is checked out in another worktree
  if git worktree list | grep -q "\\[$BRANCH_NAME\\]"; then
    error "Branch '$BRANCH_NAME' is already checked out in another worktree"
    info "Use: git worktree list"
    exit "$EXIT_VALIDATION_FAIL"
  fi

  # Determine worktree path
  WORKTREE_PATH=$(determine_worktree_path "$BRANCH_NAME" "$GIT_ROOT")
  info "Worktree will be created at: $WORKTREE_PATH"

  # Check if worktree already exists
  if [ -d "$WORKTREE_PATH" ]; then
    error "Worktree directory already exists: $WORKTREE_PATH"
    info "To remove: git worktree remove \"$WORKTREE_PATH\""
    exit "$EXIT_VALIDATION_FAIL"
  fi

  # Export variables for cleanup trap
  export WORKTREE_PATH
  export WORKSPACE_FILE

  # Create git worktree
  info "Creating worktree at $WORKTREE_PATH..."
  if ! git worktree add "$WORKTREE_PATH" "$BRANCH_NAME" 2>&1; then
    error "Failed to create git worktree"
    exit "$EXIT_GIT_ERROR"
  fi
  success "Worktree created successfully"

  # Update workspace file
  info "Updating workspace file..."

  local WORKSPACE_NAME="${BRANCH_NAME}"
  local RELATIVE_PATH=".worktrees/${BRANCH_NAME}"

  # Check if folder already in workspace
  if jq -e ".folders[] | select(.path == \"$RELATIVE_PATH\")" "$WORKSPACE_FILE" >/dev/null 2>&1; then
    warning "Folder already in workspace, skipping workspace update"
  else
    local TEMP_WORKSPACE="${WORKSPACE_FILE}.tmp"
    if jq --arg name "$WORKSPACE_NAME" --arg path "$RELATIVE_PATH" \
      '.folders += [{"name": $name, "path": $path}]' \
      "$WORKSPACE_FILE" > "$TEMP_WORKSPACE" && jq empty "$TEMP_WORKSPACE" 2>/dev/null; then
      mv "$TEMP_WORKSPACE" "$WORKSPACE_FILE"
      success "Workspace file updated"
    else
      error "Failed to update workspace file"
      rm -f "$TEMP_WORKSPACE"
      exit "$EXIT_FILE_ERROR"
    fi
  fi

  # Initialize spec-kit in worktree (if specify CLI is available)
  if command -v specify >/dev/null 2>&1; then
    info "Initializing spec-kit in worktree..."
    if (cd "$WORKTREE_PATH" && specify init . --ai claude --here --force) 2>&1; then
      success "Spec-kit initialized"
      # Restore constitution from git (specify init overwrites it with a blank template)
      (cd "$WORKTREE_PATH" && git checkout HEAD -- .specify/memory/constitution.md 2>/dev/null) || true
      success "Constitution preserved"
    else
      warning "Failed to initialize spec-kit (specify CLI error)"
    fi
  else
    info "Skipping spec-kit initialization (specify CLI not found)"
  fi

  # Display success message
  echo ""
  success "Worktree setup complete!"
  info "  Worktree: $WORKTREE_PATH"
  info "  Branch: $BRANCH_NAME"
  echo ""
  info "→ To see the new folder, reload the workspace:"
  info "  Press Ctrl+Shift+P → 'Workspaces: Reload Workspace'"
  echo ""
}

# Execute main function
main "$@"

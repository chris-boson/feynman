#!/usr/bin/env bash

# =============================================================================
# Git Worktree Removal Automation
# =============================================================================
#
# Description:
#   Removes a git worktree, optionally deletes the branch, and updates the
#   VS Code workspace configuration.
#
# Usage:
#   ./scripts/remove_worktree.sh [branch-name]
#
# Arguments:
#   [branch-name]  Optional. If not provided, shows interactive selection.
#
# Examples:
#   ./scripts/remove_worktree.sh              # Interactive mode
#   ./scripts/remove_worktree.sh 005-test    # Direct removal
#
# Exit Codes:
#   0   Success
#   64  Prerequisites failed
#   65  Validation failed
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

# Get list of worktrees excluding the main one
get_worktrees() {
  local git_root
  git_root=$(git rev-parse --show-toplevel)

  # Get worktrees, exclude the main repo
  git worktree list --porcelain | grep "^worktree " | cut -d' ' -f2 | while read -r path; do
    if [ "$path" != "$git_root" ]; then
      basename "$path"
    fi
  done
}

# Interactive worktree selection
select_worktree() {
  local worktrees
  mapfile -t worktrees < <(get_worktrees)

  if [ ${#worktrees[@]} -eq 0 ]; then
    error "No worktrees found (excluding main repository)"
    exit "$EXIT_VALIDATION_FAIL"
  fi

  # Output to stderr so only the final selection goes to stdout
  info "Available worktrees:" >&2
  echo "" >&2
  local i=1
  for wt in "${worktrees[@]}"; do
    echo "  $i) $wt" >&2
    ((i++))
  done
  echo "" >&2

  read -rp "Select worktree to remove (1-${#worktrees[@]}) or 'q' to quit: " selection

  if [ "$selection" = "q" ] || [ "$selection" = "Q" ]; then
    info "Cancelled" >&2
    exit 0
  fi

  if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#worktrees[@]} ]; then
    error "Invalid selection"
    exit "$EXIT_VALIDATION_FAIL"
  fi

  # Only the selected worktree name goes to stdout
  echo "${worktrees[$((selection-1))]}"
}

# Remove worktree
remove_worktree() {
  local branch_name="$1"
  local git_root
  git_root=$(git rev-parse --show-toplevel)
  local worktree_path="${git_root}/.worktrees/${branch_name}"

  # Check if worktree exists
  if ! git worktree list | grep -q "$worktree_path"; then
    error "Worktree not found: $worktree_path"
    exit "$EXIT_VALIDATION_FAIL"
  fi

  info "Removing worktree: $worktree_path"
  if git worktree remove "$worktree_path" 2>&1; then
    success "Worktree removed"
  else
    warning "Worktree removal failed, trying with --force"
    if git worktree remove --force "$worktree_path" 2>&1; then
      success "Worktree force-removed"
    else
      error "Failed to remove worktree"
      exit "$EXIT_GIT_ERROR"
    fi
  fi
}

# Remove branch
remove_branch() {
  local branch_name="$1"

  # Check if branch exists
  if ! git rev-parse --verify "$branch_name" >/dev/null 2>&1; then
    warning "Branch '$branch_name' not found, skipping branch deletion"
    return 0
  fi

  # Ask for confirmation
  read -rp "Delete branch '$branch_name'? (y/N): " confirm

  if [ "$confirm" = "y" ] || [ "$confirm" = "Y" ]; then
    if git branch -D "$branch_name" 2>&1; then
      success "Branch deleted"
    else
      error "Failed to delete branch"
      exit "$EXIT_GIT_ERROR"
    fi
  else
    info "Branch kept"
  fi
}

# Update workspace file
update_workspace() {
  local branch_name="$1"
  local git_root
  git_root=$(git rev-parse --show-toplevel)
  local workspace_file="${git_root}/feynman.code-workspace"

  if [ ! -f "$workspace_file" ]; then
    warning "Workspace file not found, skipping workspace update"
    return 0
  fi

  # Check if jq is installed
  if ! command -v jq >/dev/null 2>&1; then
    warning "jq not installed, skipping workspace update"
    return 0
  fi

  info "Updating workspace file..."

  local relative_path=".worktrees/${branch_name}"

  local temp_workspace="${workspace_file}.tmp"
  if jq --arg path "$relative_path" \
    '.folders = [.folders[] | select(.path != $path)]' \
    "$workspace_file" > "$temp_workspace" && jq empty "$temp_workspace" 2>/dev/null; then
    mv "$temp_workspace" "$workspace_file"
    success "Workspace file updated"
  else
    error "Failed to update workspace file"
    rm -f "$temp_workspace"
    exit "$EXIT_FILE_ERROR"
  fi
}

# Main script execution
main() {
  # Check if we're in a git repository
  if ! git rev-parse --git-dir >/dev/null 2>&1; then
    error "Not in a git repository"
    exit "$EXIT_PREREQ_FAIL"
  fi

  local branch_name

  # If no argument provided, show interactive selection
  if [ $# -lt 1 ]; then
    branch_name=$(select_worktree)
  else
    branch_name="$1"
  fi

  info "Removing worktree for branch: $branch_name"
  echo ""

  # Remove worktree
  remove_worktree "$branch_name"

  # Update workspace file
  update_workspace "$branch_name"

  # Ask about branch removal
  remove_branch "$branch_name"

  # Display success message
  echo ""
  success "Worktree removal complete!"
  echo ""
}

# Execute main function
main "$@"

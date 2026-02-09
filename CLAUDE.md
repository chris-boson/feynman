# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## General Guidelines

- Write modular, reusable code
- When implementing a feature, first write tests to define the expected behavior
- Only add comments or docstrings sparingly
  - Explain why something is done, not what is being done
- Prefer composition over inheritance
- Never add "Co-Authored-By: Claude" to git commits

**Test-First Development**: Write tests BEFORE implementing features:
1. Define expected behavior
2. Run tests to confirm they fail (red)
3. Implement the feature
4. Run tests to confirm they pass (green)
5. Refactor if needed while keeping tests green

## Project Status

This is a new repository. No code or build system has been established yet.

## License

MIT License - see LICENSE file.

## Active Technologies
- TypeScript 5.x (per constitution and existing scaffold) + Next.js 14+ (App Router), React 18, Zustand (state), Zod (validation) (004-integration-framework)
- Local storage for configuration persistence (browser localStorage + server-side JSON file for credentials) (004-integration-framework)

- TypeScript 5.7.2, Node.js 20.x LTS + Next.js 14.2.35 (App Router), React 18.3.1, Tailwind CSS 3.4.17, react-grid-layout (grid management) (003-dashboard-widgets)
- localStorage for widget positions/sizes (with future backend API abstraction) (003-dashboard-widgets)

- TypeScript 5.x, Node.js 20.x LTS + Next.js 14+ (App Router), React 18, Tailwind CSS 3.4+, shadcn/ui (001-project-scaffolding)
- N/A (no persistent storage in scaffold; future features will add) (001-project-scaffolding)
- Bash (POSIX-compatible with bash extensions) + git, jq (JSON processor) (002-worktree-scripts)
- N/A (filesystem operations only) (002-worktree-scripts)

## Recent Changes

- 001-project-scaffolding: Added TypeScript 5.x, Node.js 20.x LTS + Next.js 14+ (App Router), React 18, Tailwind CSS 3.4+, shadcn/ui

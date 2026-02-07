<!--
  SYNC IMPACT REPORT
  ==================
  Version change: 1.0.0 → 1.1.0

  Modified principles:
    - I. Mobile-First UX → I. Cross-Platform UX (expanded to web + iPhone as equal targets)
    - II. Integration Architecture (expanded with specific v1 vendor targets)

  Added sections:
    - Target Integrations (v1) - specific vendor list with API notes
    - Technology Stack - concrete recommendation (Next.js PWA)

  Removed sections: None

  Templates requiring updates:
    ✅ plan-template.md - No updates needed (Constitution Check section is generic)
    ✅ spec-template.md - No updates needed (technology-agnostic)
    ✅ tasks-template.md - No updates needed (structure-agnostic)

  Follow-up TODOs: None
-->

# Feynman Home Dashboard Constitution

## Core Principles

### I. Cross-Platform UX

The application MUST deliver an exceptional experience on both desktop web browsers and iPhone,
treating both platforms as first-class citizens.

- The interface MUST be fully functional on desktop (1920x1080 minimum) and iPhone (375px width)
- Desktop: optimize for mouse interaction, information density, and multi-panel layouts
- iPhone: touch-optimized with 44x44pt minimum tap targets, thumb-friendly navigation
- Responsive design MUST adapt gracefully—not just scale, but reorganize for each context
- Performance budgets: first contentful paint under 1.5s, time-to-interactive under 3s
- iPhone users MUST be able to "Add to Home Screen" for app-like experience

**Rationale**: A home dashboard is used both at a desk (monitoring, configuration) and on the go
(quick checks, manual overrides). Both contexts deserve optimized experiences.

### II. Integration Architecture

The system MUST provide a unified abstraction layer over heterogeneous home automation systems
without coupling tightly to any single vendor.

- Each vendor integration MUST be encapsulated behind a provider interface
- Provider implementations MUST be independently testable without requiring physical hardware
- Adding a new integration MUST NOT require changes to core dashboard logic
- Data normalization: all device states MUST be transformed to a common internal model
- Provider failures MUST be isolated—one offline system MUST NOT affect others

**Rationale**: Home automation ecosystems are fragmented. A clean integration layer protects
the dashboard from vendor churn and enables users to mix systems freely.

### III. Real-Time Responsiveness

Device state changes MUST propagate to the UI within 2 seconds under normal network conditions,
and user commands MUST execute with immediate visual feedback.

- The system MUST use WebSocket or Server-Sent Events for real-time updates
- Optimistic UI updates MUST be applied immediately, with reconciliation on confirmation
- State synchronization failures MUST be surfaced clearly to the user
- Polling fallback MUST exist for vendors lacking push capability (maximum 30-second interval)

**Rationale**: A home dashboard that shows stale data erodes trust. Users expect immediate
feedback when toggling devices—the UI must reflect this expectation.

### IV. Visual Excellence

The dashboard MUST be "beautiful" as a core requirement, not an afterthought. Aesthetics
directly impact user satisfaction and willingness to use the app daily.

- Design MUST support both light and dark modes with proper contrast ratios (WCAG AA minimum)
- Animations MUST be purposeful, smooth (60fps), and respect reduced-motion preferences
- Typography, spacing, and color MUST follow a consistent design system
- Device/vendor iconography MUST be clear at small sizes (24x24 minimum)
- The dashboard MUST feel cohesive regardless of which integrations are enabled
- Data visualizations (charts, gauges) MUST be intuitive and glanceable

**Rationale**: Users choose smart home apps partly on aesthetics. A beautiful dashboard
becomes a daily tool; an ugly one gets abandoned.

### V. Reliability & Offline Support

The system MUST degrade gracefully when network connectivity is limited or integrations
are temporarily unavailable.

- Core UI MUST render with cached data when offline; clearly indicate stale state
- Individual integration failures MUST NOT crash or block the entire dashboard
- Error states MUST be actionable: retry buttons, diagnostic info, help links
- Historical data (solar production, temperatures) MUST be viewable offline from cache
- The app MUST NOT require authentication to view cached device states

**Rationale**: Home networks are imperfect. A dashboard that becomes unusable during an
internet outage fails its users precisely when they need manual control.

## Target Integrations (v1)

The following vendor integrations are in scope for the initial release:

| Vendor           | Category         | API Type     | Notes                                           |
| ---------------- | ---------------- | ------------ | ----------------------------------------------- |
| **Kostal Solar** | Solar Inverter   | REST (local) | Plenticore/PIKO inverters expose local REST API |
| **MyPV**         | Heating Rod      | REST (local) | AC ELWA 2 / AC THOR; local Modbus or REST       |
| **Awair**        | Air Quality      | REST (cloud) | Awair Element; OAuth2 cloud API                 |
| **Warema**       | Blinds/Shading   | REST (local) | WMS WebControl Pro; local REST API              |
| **Porsche**      | Electric Vehicle | REST (cloud) | Porsche Connect API; OAuth2, rate-limited       |

**Integration Priority**:

1. Kostal Solar — core energy production data
2. MyPV — energy consumption/diversion visibility
3. Awair Element — indoor environment monitoring
4. Warema — actionable controls (open/close blinds)
5. Porsche — EV charging status (stretch goal, complex OAuth)

**Common Patterns**:

- Local APIs (Kostal, MyPV, Warema): poll on local network, no cloud dependency
- Cloud APIs (Awair, Porsche): require credential storage, handle rate limits, cache aggressively

## Technology Stack

**Recommended approach**: Progressive Web App (PWA) with Next.js

| Layer          | Technology                | Rationale                                                   |
| -------------- | ------------------------- | ----------------------------------------------------------- |
| **Framework**  | Next.js 14+ (App Router)  | React ecosystem, SSR for fast loads, API routes for backend |
| **Language**   | TypeScript                | Type safety across frontend and backend                     |
| **Styling**    | Tailwind CSS + shadcn/ui  | Rapid beautiful UI, consistent design system                |
| **State**      | Zustand or TanStack Query | Lightweight, excellent for real-time data                   |
| **Real-time**  | Server-Sent Events        | Simpler than WebSocket for unidirectional updates           |
| **Charts**     | Recharts or Tremor        | React-native charting, responsive                           |
| **PWA**        | next-pwa                  | Service worker, offline support, installable                |
| **Testing**    | Vitest + Playwright       | Fast unit tests, cross-browser E2E                          |
| **Deployment** | Vercel or self-hosted     | Edge functions, or Docker for home server                   |

**Why PWA over Native App**:

- Single codebase for desktop and mobile
- No App Store approval delays for iteration
- "Add to Home Screen" provides app-like experience on iPhone
- Offline support via service workers
- Can transition to React Native later if native features needed

**Backend Considerations**:

- API routes in Next.js handle vendor API proxying
- Credentials stored server-side (never exposed to browser)
- Local vendor APIs accessed from server running on home network
- Consider deploying on a Raspberry Pi or NAS for local-first operation

## Development Workflow

All contributions to this project MUST adhere to the following workflow:

- **Branch Strategy**: Feature branches from `main`; squash-merge after review
- **Code Review**: All changes require at least one approval before merge
- **Testing Requirements**:
  - Unit tests for business logic and data transformations
  - Integration tests for provider implementations (mocked vendor responses)
  - E2E tests for critical user journeys (desktop + mobile viewports)
- **Documentation**: Provider integration guides MUST document authentication and data models
- **Commit Messages**: Use conventional commits format (`feat:`, `fix:`, `docs:`, etc.)

## Governance

This constitution establishes the foundational principles for the Feynman Home Dashboard project.
All design decisions, code reviews, and architectural choices MUST be evaluated against these
principles.

**Amendment Process**:

1. Propose changes via pull request to this file
2. Changes require explicit approval from project maintainers
3. Breaking changes (principle removal or redefinition) require migration plan
4. Version increments follow semantic versioning (see below)

**Versioning Policy**:

- MAJOR: Backward-incompatible governance changes (principle removal, fundamental redefinition)
- MINOR: New principles added, existing principles materially expanded
- PATCH: Clarifications, wording improvements, typo fixes

**Compliance Review**:

- All PRs MUST reference applicable principles when introducing architectural changes
- Deviations from principles MUST be documented with justification in plan.md Complexity Tracking
- Periodic reviews (quarterly) to assess principle relevance and update as needed

**Version**: 1.1.0 | **Ratified**: 2025-02-07 | **Last Amended**: 2025-02-07

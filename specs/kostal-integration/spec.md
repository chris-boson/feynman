---
security_modules:
- input-defense
- logging-errors
- api-services
- authn-sessions
- infra-config
- sensitive-data
- third-party
---
# Feature Specification: Kostal Solar Inverter Integration

**Feature Branch**: `kostal-integration`  
**Created**: 2026-04-26  
**Status**: Draft  
**Input**: User description: "Kostal Solar inverter integration"

## User Scenarios & Testing *(mandatory)*

### User Story 1 - View Live Solar Energy Data (Priority: P1)

As a homeowner with a Kostal solar inverter, I want to see real-time solar production, home consumption, and grid exchange data on the dashboard so I can understand my current energy situation at a glance.

**Why this priority**: This is the core value of the integration. Without live energy data, the Kostal integration delivers no user value.

**Independent Test**: Can be fully tested by adding a Kostal integration, opening the dashboard, and observing live power values update in real time — delivers immediate energy monitoring value.

**Acceptance Scenarios**:

1. **Given** a configured Kostal integration, **When** the dashboard loads, **Then** solar production (W), home consumption (W), grid power (W, with feed-in vs draw direction), battery state of charge (%), and battery power (W) are all displayed and update automatically.
2. **Given** the inverter is actively producing solar power, **When** I view the dashboard, **Then** the values refresh at least every 10 seconds and accurately reflect current production.
3. **Given** the grid is in feed-in state, **When** I view grid power, **Then** the display clearly indicates the direction (exporting to grid vs drawing from grid).

---

### User Story 2 - Configure Kostal Connection (Priority: P1)

As a homeowner, I want to add and configure my Kostal inverter as an integration so the dashboard can start fetching data from it.

**Why this priority**: Configuration is a prerequisite for all other stories; without it nothing works.

**Independent Test**: Can be fully tested by navigating to integration settings, entering the inverter's local network address, saving, and confirming the connection status changes to "connected."

**Acceptance Scenarios**:

1. **Given** no Kostal integration exists, **When** I add a new integration and select Kostal, **Then** I am prompted for the inverter's hostname/IP and an optional password.
2. **Given** valid connection details, **When** I save the integration, **Then** the system attempts authentication and displays "connected" with a green status indicator.
3. **Given** an incorrect hostname, **When** I save the integration, **Then** the system displays a clear error message indicating it could not reach the device.
4. **Given** a previously configured integration, **When** I edit it, **Then** I can update the hostname or password and reconnect.

---

### User Story 3 - Battery Status Visibility (Priority: P2)

As a homeowner, I want to see my battery's state of charge and current charge/discharge power so I can decide whether to shift loads or monitor self-sufficiency.

**Why this priority**: Battery visibility is high-value but secondary to basic solar/grid data. Requires the P1 data pipeline to already function.

**Independent Test**: Can be fully tested by observing battery SoC (%) and battery power (W, with charge vs discharge direction) independently of other energy flows.

**Acceptance Scenarios**:

1. **Given** a battery is installed, **When** I view the dashboard, **Then** I see battery SoC percentage and current charge/discharge rate in watts.
2. **Given** the battery is charging, **When** I view battery power, **Then** the display clearly distinguishes charging (negative/inward) from discharging (positive/outward).
3. **Given** no battery is installed or battery data is unavailable, **When** I view the dashboard, **Then** battery fields are gracefully hidden or show "unavailable" without breaking the layout.

---

### User Story 4 - Integration Health & Error Recovery (Priority: P2)

As a homeowner, I want to know when the dashboard can't reach my inverter and have it recover automatically so I don't need to manually intervene after a network hiccup.

**Why this priority**: Essential for reliability, but only relevant once the integration is working. Addresses the unavoidable reality of home network instability.

**Independent Test**: Can be tested by temporarily disconnecting the inverter from the network and observing the dashboard show a stale-data indicator, then reconnecting and verifying auto-recovery.

**Acceptance Scenarios**:

1. **Given** the inverter becomes unreachable, **When** a data fetch fails, **Then** the dashboard displays a "connection lost" or "stale data" indicator rather than last-known values silently.
2. **Given** the session expires (auth token no longer valid), **When** the next data fetch occurs, **Then** the system automatically re-authenticates without user intervention.
3. **Given** the inverter was unreachable, **When** connectivity is restored, **Then** live data resumes automatically within one poll interval.
4. **Given** a persistent failure lasting more than 60 seconds, **When** I view the integration settings, **Then** a diagnostic error message is shown to help me troubleshoot.

---

### Edge Cases

- What happens when only one PV string is producing (the other is shaded or inactive)?
- How does the system handle an inverter restart mid-session (session ID invalidated)?
- What if the inverter returns partial data (some fields missing from the response)?
- What happens when the home network is unavailable but the app is open (offline state)?
- What if the configured hostname changes (DHCP reassignment)?

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The system MUST allow users to configure a Kostal inverter integration by providing a hostname/IP address and an optional password.
- **FR-002**: The system MUST authenticate with the inverter before fetching data using the inverter's required authentication protocol, and re-authenticate automatically when the session expires or returns an authentication error.
- **FR-003**: The system MUST poll the inverter for live process data at a configurable interval, defaulting to 5 seconds.
- **FR-004**: The system MUST surface the following normalized energy metrics: solar production (W), home consumption (W), grid power (W with sign indicating direction), battery state of charge (%), and battery power (W with sign indicating direction).
- **FR-005**: The system MUST emit normalized integration events that conform to the existing integration framework's event model, one event per metric per poll cycle.
- **FR-006**: The system MUST isolate inverter polling failures so they do not affect other integrations or crash the dashboard.
- **FR-007**: The system MUST display a visible staleness or error indicator when the inverter has been unreachable for more than one poll interval.
- **FR-008**: Users MUST be able to disconnect or remove the Kostal integration from the dashboard settings.
- **FR-009**: The system MUST NOT expose inverter credentials (password) to the browser or include them in client-side responses.
- **FR-010**: The system MUST gracefully handle partial data responses — if a field is absent, that metric is marked unavailable rather than causing an error. Battery absence is inferred when battery module fields are consistently absent from the API response; a 0% SoC with fields present indicates a discharged battery, not absent hardware.
- **FR-011**: The system MUST trigger an immediate first data poll upon successful integration configuration save, without waiting for the next scheduled interval tick.

### Key Entities

- **Kostal Integration Config**: Represents the user's configured connection to a specific inverter. Attributes: hostname/IP, optional password (sensitive, stored server-side), poll interval, enabled/disabled state.
- **Energy Snapshot**: A point-in-time reading from the inverter. Contains solar production, home consumption, grid power, battery SoC, battery power, and a timestamp.
- **Integration Event**: A normalized event emitted by the adapter for each metric, conforming to the integration framework's event contract.
- **Session**: The authenticated session with the inverter. Has an ID and an unknown lifetime; must be re-created on authentication failure.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Live energy data appears on the dashboard within 10 seconds of adding a valid Kostal integration configuration.
- **SC-002**: Data updates are visible to the user at least every 10 seconds under normal local network conditions.
- **SC-003**: After a network interruption, the integration recovers and resumes live data automatically within 15 seconds of connectivity being restored — no user action required.
- **SC-004**: Adding a Kostal integration and seeing the first live data reading takes under 2 minutes from start to finish.
- **SC-005**: An inverter failure or network outage is surfaced to the user within one poll interval of the failure being detected.
- **SC-006**: The Kostal integration has no measurable impact on the dashboard load time or responsiveness for users who have not configured it.

## Assumptions

- The Kostal inverter is on the same local network as the server running the dashboard (local API access, not cloud-routed).
- The default inverter password is empty (as confirmed by research); users with a custom password can supply it. When no password is provided, the system MUST still execute the full authentication protocol using an empty string as the password credential — authentication is never skipped.
- The inverter API version `0.2.0` is the target; older firmware versions are out of scope.
- Per-string PV power (pv1/pv2 breakdown), per-phase grid data, and energy statistics (daily yield, CO2 savings) are out of scope for v1 but the data model should not preclude adding them later.
- The integration framework from feature `004-integration-framework` is already in place and provides the adapter, event, and credential storage contracts.
- Polling-only; no push or WebSocket API is available on this device.
- Session lifetime from the inverter is unknown; re-authentication on 401 is the recovery strategy.

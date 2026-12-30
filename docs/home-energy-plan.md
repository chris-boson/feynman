# Home energy dashboard: implementation plan

Written 2026-11-15 for an implementing agent that starts without context. Everything under "Verified facts" was read from the real devices that day. Anything marked **unverified** must not be built on until checked.

## Goal

One page that shows where the house's energy comes from and goes: solar, battery, grid, house, heating rod. Later the car, the heating system, and a few safe controls. Monitoring comes first. The owner said the customizable widget system "went a bit overboard"; this plan adds no more of it.

## Decisions

The owner reviewed the first version on 2026-11-15 and overruled the earlier defaults: one person uses this, Claude is the only integration point, so the app is one page tuned to that person.

| Decision | Choice | Why |
|---|---|---|
| Pages | One page at `/`. No nav, no widget grid, no Integrations UI. `/energy` redirects to `/`. | "Make it hyper optimized for MY usage and strip all the garbage." |
| Device configuration | Git-ignored `feynman.config.json` at the repo root, validated with each adapter's Zod schema. No add/edit/delete API or UI. | Devices are fixed; Claude edits the file. |
| Server shape | `runtime.ts`: one adapter per config block, started from `instrumentation.ts`, latest state per device, one SSE stream, one snapshot endpoint, the history endpoint. | Proportionate to one fixed set of devices. |
| Control loop / rule engine | None. Only settings that live inside the devices. | It runs on a laptop that sleeps. |
| evcc | Deferred until there is a smart wallbox and an always-on host. | Battery and heating rod already regulate themselves; the car cannot be modulated on today's charger. |
| History source | The inverter's own 5-minute log. No sampler. | Survives the laptop being off. |
| Chart library | `recharts` | Already used. |
| Dark mode | Out of scope. | Owner: it does not matter. |

## Hard rules

1. **Tests never touch the LAN, the real config file or the real cache.** Mock `fetch`; `tests/setup/isolate.ts` points `FEYNMAN_CONFIG` and the cache directory at a temp directory.
2. **No writes to any device** except from an explicit user action in the UI, with a confirmation dialog and a read-back afterwards. No scheduled or automatic writes. Exception (owner, 2026-12-24): the Warema blinds in the iPhone app move on a single tap, without a dialog. The iPhone app can also change the Taycan's charging target, with a dialog and a read-back (owner, 2026-12-30), and switch the Viessmann boiler between normal and standby, also with a dialog and a read-back (owner, 2026-12-30). Everything else so far is read-only.
3. **Commit after each stage** with a live read-only check first. Never push unless the owner asks.
4. **Repo rules (CLAUDE.md):** tests first (red, then green), modular code, composition over inheritance, comments only for "why", never add `Co-Authored-By` to commits.
5. **No secrets or identifiers in the repo:** no passwords, account e-mail addresses, serial numbers or MAC addresses in code, fixtures or docs. Device hosts live only in the git-ignored `feynman.config.json`; the committed example uses placeholder hosts.
6. **Every stage ends with a live read-only check** against the real devices, and fixtures are trimmed copies of real responses.
7. **Keep stable:** `adapters/base.ts`, `adapters/polling.ts`, `adapters/host-guard.ts` and `src/lib/integrations/types.ts` keep their paths and exports; other adapters build on them.
8. **Stop and ask** when a step needs something listed under "Blocked tracks" or "Unverified".

## Non-goals

- New widget types, catalog or grid features.
- Automation, surplus rules, schedulers, evcc.
- Cloud APIs (my-PV cloud, Kostal portal). The local interfaces are enough.
- Deleting the owner's stored integration records without asking.

## Current state

- **Stack:** Next.js 14.2 App Router, React 18, TypeScript, Tailwind, Zod, recharts, Vitest. Dev server: `npm run dev` on port 3034.
- **Config:** `feynman.config.json` (git-ignored; `FEYNMAN_CONFIG` overrides the path): `devices.<adapterId>` blocks plus owner settings `car.minChargeW` (default 4100), `car.detectAboveW` (default 3800, must be below `minChargeW`), `house.baseLoadW` (default 250). Parsed by `src/lib/config.ts`; settings schema in `src/lib/settings.ts`.
- **Devices:** `src/lib/integrations/adapters/index.ts` maps config block names to adapter factories (`kostal`, `mypv`). `runtime.ts` connects each, retries a failed connect forever (5 s doubling to 60 s), marks a device offline when no state has arrived for three poll intervals (at least 30 s), and tears down and reconnects after two minutes offline. `server.ts` holds the one runtime on `globalThis` and `instrumentation.ts` starts it at server start.
- **API:** `GET /api/snapshot`, `GET /api/stream` (SSE), `GET /api/energy/history?date=` (one day's rows and totals), `GET /api/energy/days?from=&to=` (cached per-day totals, the earliest log day, backfill progress).
- **History:** `src/lib/energy/days.ts` turns log rows into per-day totals (solar, house by source, bought, battery in/out, car est., export candidate). A row belongs to the Berlin day of its interval midpoint, so the 00:00:07 row closes the previous day. `day-store.ts` keeps each finished day as one JSON file in `.data/energy-days-v1/` (`FEYNMAN_DATA_DIR` overrides `.data`); today, and yesterday before 00:15, are never written. `backfill.ts` finds the log's first day by binary search, then fills missing days newest first in 7-day downloads, resumable after a restart. Every log download, background or interactive, goes through one serial queue (`log-queue.ts`), where a Day view request jumps ahead of waiting backfill chunks but never runs beside one. `history-service.ts` serves a day from the store or downloads it, and keeps an uncached day (today) in memory for two minutes. UI: Day (5-minute areas, SoC strip, hover values), Week, 30 days and Year (bars from cached days).
- **UI:** one page at `/` (`EnergyPage` → `EnergyView`), fed by `useHome()` from the SSE stream. Top: a one-sentence situation (`now.ts`) and a small device-health line. Then an SVG flow diagram (solar, grid, battery, house; heating rod and car hang off the house; line weight = power, dashes run in the flow direction, the car line is dashed and marked est.), the spare-solar-for-the-car indicator (`surplus.ts`), one row of today's totals (`today.ts`), then history. Offline devices grey their nodes and say since when.
- **Pure logic:** `src/lib/energy/` — `now.ts` (directions, links, sentence, balance check), `surplus.ts`, `car.ts` (live inference and night-block detection), `today.ts`, `format.ts`, `dates.ts`.
- **Old data:** `.data/integrations.json` from the removed CRUD framework is no longer read; it is left on disk.

## Verified facts

### Kostal inverter

- Host from config (today `192.168.2.98`), plant-owner login with an empty password, role `USER`. REST API 0.2.0, firmware 01.30.12092. 7 kVA, 3 phases, 2 PV inputs plus a battery on DC3.
- Modules: `devices:local`, `devices:local:ac`, `devices:local:battery`, `devices:local:powermeter`, `devices:local:pv1`, `devices:local:pv2`, `scb:statistic:EnergyFlow`, and others.

Live values (`POST /api/v1/processdata`), sample from a moment with 1.4 kW PV, battery empty, 0.4 kW grid import:

```json
{
  "devices:local": {"Dc_P": 1425.5, "Grid_P": 444, "Home_P": 1824, "HomePv_P": 1376, "HomeGrid_P": 446, "HomeBat_P": 0, "HomeOwn_P": 1376, "PV2Bat_P": 4, "Grid2Bat_P": 0, "Bat2Grid_P": 0},
  "devices:local:pv1": {"P": 1425.4, "U": 679.5, "I": 2.1},
  "devices:local:pv2": {"P": -0.1, "U": 0.9, "I": 0},
  "devices:local:battery": {"SoC": 5, "P": -1, "U": 307.8, "Cycles": 492, "WorkCapacity": 8760}
}
```

| Quantity | Source | Sign / note |
|---|---|---|
| Solar production | `pv1.P + pv2.P` | DC watts. `Dc_P` also includes battery discharge, so do not use it. |
| House consumption | `Home_P` | Equals `HomePv_P + HomeBat_P + HomeGrid_P`. Assumed to include the heating rod and the car (see Unverified). |
| Grid | `Grid_P` | Positive = import (verified). Negative = export (inferred, not observed). |
| Battery power | `devices:local:battery` `P` | Positive = discharge (verified: +1335 W while `HomeBat_P` was 1287 W). |
| Battery SoC | `SoC` | Percent. |

Daily statistics ids are `Statistic:<Name>:<Day|Month|Year|Total>` in module `scb:statistic:EnergyFlow`. Names: `Yield`, `EnergyHome`, `EnergyHomePv`, `EnergyHomeBat`, `EnergyHomeGrid`, `EnergyChargePv`, `EnergyChargeGrid`, `EnergyChargeInvIn`, `EnergyDischarge`, `EnergyDischargeGrid`, `EnergyPv1`, `EnergyPv2`, `EnergyPv3`, `Autarky`, `OwnConsumptionRate`, `CO2Saving`. Sample:

```json
{"Statistic:Yield:Day": 956.7, "Statistic:EnergyPv1:Day": 1358.4, "Statistic:EnergyPv2:Day": 0, "Statistic:EnergyHome:Day": 35485.1, "Statistic:EnergyHomePv:Day": 947.3, "Statistic:EnergyHomeBat:Day": 7.6, "Statistic:EnergyHomeGrid:Day": 34529.5, "Statistic:EnergyChargePv:Day": 281.1, "Statistic:EnergyDischarge:Day": 8.2, "Statistic:Autarky:Day": 2.7, "Statistic:OwnConsumptionRate:Day": 99.8, "Statistic:CO2Saving:Day": 669.7}
```

Energy values are Wh, rates are percent. `Yield` is not PV energy: in this sample it is 957 Wh while the PV inputs produced 1358 Wh (`EnergyPv1 + EnergyPv2`). Use `EnergyPv1:Day + EnergyPv2:Day` for "solar today" in the UI and show `Yield` separately, if at all, as inverter output.

History log: `POST /api/v1/logdata/download` with `{"begin": "YYYY-MM-DD", "end": "YYYY-MM-DD"}` returns tab-separated text, one row per 5 minutes, after a 6-line German header. Columns:

```
Zeit  DC1 U  DC1 I  DC1 P  DC1 T  DC1 S  DC2 U  DC2 I  DC2 P  DC2 T  DC2 S  DC3 U  DC3 I  DC3 P  DC3 T  DC3 S  AC1 U  AC1 I  AC1 P  AC1 T  AC2 U  AC2 I  AC2 P  AC2 T  AC3 U  AC3 I  AC3 P  AC3 T  AC F  FC I  Ain1  Ain2  Ain3  Ain4  AC S  Err  ENS S  ENS Err  SH1 P  SH2 P  SH3 P  SC1 P  SC2 P  SC3 P  HC1 P  HC2 P  HC3 P  SOC H  BAT Te  BAT Cy  KB S  total E  OWN E  HOME E  Iso R  Ereignis
```

`Zeit` is a true UTC Unix timestamp, and a requested day is cut at local midnight (the first row for `begin=2026-11-14` was 23:00 UTC on the 13th). Missing values are `-`. `DC1 P`/`DC2 P` are the PV inputs, `DC3 P` the battery, `SOC H` the battery SoC.

Clocks: the inverter's `scb:time` `DateTime` is local time (Europe/Berlin), not UTC. The heating rod's `loctime` runs one hour ahead (`utc_cor` = 2, summer offset left on); its `unixtime` is correct. Never display the rod's `loctime`.

Settings (`GET /api/v1/settings` lists ids with access level; values via `POST /api/v1/settings`):

- `scb:modbus`: `ModbusEnable` = 1, `ModbusUnitId` = 71 (port 1502). The heating rod depends on this; never change it.
- `devices:local` `Battery:ExternControl` = 0, read-only for the plant owner. Taken as "external battery control not enabled".
- Plant owner has read-write access to `Battery:MinSoc` (currently 5), `Battery:Strategy`, `Battery:SmartBatteryControl:Enable`, `Battery:DynamicSoc:Enable`, `Battery:TimeControl:Enable` (currently 0) and `Battery:TimeControl:ConfMon` … `ConfSun`. Each `Conf*` value is a 96-character string, one digit per quarter hour, all `0` today.
- A bulk read of every `devices:local` setting fails with 404 because some ids are write-only. Read ids individually or in known-good groups.

### Heating rod (my-PV AC ELWA-E)

- Host from config (today `192.168.2.117`), firmware 00206.02. Plain HTTP, no login.
- `GET /mypv_dev.jsn` → `{"device": "AC ELWA-E", "number": 1, "sn": "…", "fwversion": "00206.02"}`
- `GET /data.jsn`, relevant fields from a real response:

```json
{"device": "AC ELWA-E", "fwversion": "00206.02", "status": 3, "power": 0, "boostpower": 0, "temp1": 595, "ww1target": 747, "boostactive": 0, "ctrlstate": "Conn. to Adj.Modbus P=-9", "blockactive": 0, "surplus": -9, "m0sum": -9, "tempchip": 33, "unixtime": 1794736178}
```

- `GET /setup.jsn` holds the configuration. Relevant: `ctrl` = 102, `iip` = the Kostal's address, `amid` = 71, `amp` = 1502, `ptarget` = -50, `tout` = 10, `bstmode` = 0.
- The rod regulates itself: it reads the Kostal's grid meter over Modbus and aims for 50 W export. Leave that loop alone.

### Network

- The Kostal and the heating rod sit behind a Wi-Fi repeater. A first request can fail; retry once before reporting an error.

## Settled during implementation (2026-11-15)

- Log columns: `HC1 P` / `HC2 P` / `HC3 P` = house from battery / PV / grid. Integrated month-to-date they match `EnergyHomeBat` / `EnergyHomePv` / `EnergyHomeGrid` within 0.03 %. `SH1 P` = total house consumption. Each row is the mean power since the previous row. Rows every two hours carry only lifetime counters (whole kWh) and are skipped.
- Integrated `DC1 P + DC2 P` vs `EnergyPv1 + EnergyPv2`: 0.13 % off today, 0.03 % month to date (the Phase 3 check). Per-day stats for past days do not exist (only Day/Month/Year/Total).
- `DC3 P` sign: positive = discharge, as for live battery `P`.
- The log header holds no serial number.
- `instrumentation.ts` and route handlers get separate module instances in `next dev --turbo`. Without the `globalThis` holder the routes saw an empty manager. The holder now keeps the device runtime (`server.ts` `getHome()`); runtime code changes need a dev-server restart, because the held instance keeps the old code.
- Pollers only report successes, so a device that drops out is detected by the age of its last state, not by an error.
- Turbopack prints a TP1004 warning on every request for an `fs` call whose path has no constant part; file paths therefore end in a literal `.json`.

- Feed-in: `Yield − EnergyHomePv − EnergyHomeBat` reproduces the inverter's own-consumption rate at day, year and lifetime level; `gridFeedInTodayWh` uses it. Bought: `EnergyHomeGrid + EnergyChargeGrid` (the battery is sometimes charged from the grid: 1.5 kWh in November so far).
- Per interval, `HC3 P + max(0, −(AC1 P + AC2 P + AC3 P))` integrates to within 0.12 % of `EnergyHomeGrid + EnergyChargeGrid` (Nov 1–15). Negative AC power is the inverter drawing from the grid to charge the battery (matches `EnergyChargeInvIn`).
- Battery usable capacity: `devices:local:battery` `WorkCapacity` = 8760 Wh.
- Live flow splits `PV2Bat_P`, `Grid2Bat_P`, `Bat2Grid_P` exist in `devices:local` and are used for the diagram's lines.
- House load (`SH1 P`, Nov 1–15): median about 220 W at every hour; night blocks at 8.3–8.6 kW between 00:00 and 05:00 (car); daytime peaks up to 3.5 kW (one 4.2 kW spike), cause unknown. Hence `car.detectAboveW` default 3800 and `house.baseLoadW` default 250.
- Log range: a day before the log starts, or a range entirely outside it, returns HTTP 200 with only the header (0 rows). The log on this inverter starts 2025-05-16. A 7-day download takes about 18–20 s; 76 days worked; 8 months timed out.
- Feed-in per interval: `max(0, AC1 P + AC2 P + AC3 P − HC1 P − HC2 P)` summed over 2026-01-01 to 2026-11-14 (318 cached days) gives 2145.5 kWh against 2136.6 kWh from the Year stats formula (+0.42 %). Shown as "Fed in" in the history. Over Nov 1–15 alone it was +15 % of only 1.3 kWh, so short winter spans are rough. The same comparison for solar, bought and house by source: all within 0.16 %.
- Log days follow Berlin local time also in summer: every cached CEST day has 288 rows; 2026-10-25 has 300.
- Day totals check: for 2026-11-14 the cached totals match an independent integration of the raw log within 0.03 % (solar, house by source, bought, battery in/out).
- The dev server must be started from a shell: a server launched by the desktop app's preview tool could not reach the LAN devices (macOS local-network permission).

## Unverified (do not build on these without checking)

| Item | How to settle it |
|---|---|
| Meaning of digits `1` and `2` in `Battery:TimeControl:Conf*` | Owner sets one time window in the Kostal web UI; read the value back. |
| Write call for settings (believed `PUT /api/v1/settings` with `[{moduleid, settings: [{id, value}]}]`) | Read the `pykoplenti` source before the first write. |
| `Grid_P` negative = export | Observe on a sunny day with real export. 2026-11-15 afternoon: `Grid_P` −63 W while the rod's own reading of the same meter was −10 W, and the per-phase powermeter values are signed (L1 −35 W, L2 +190 W, L3 −154 W). Consistent with the assumption but too small to settle it. The page shows any power that does not balance as "… unaccounted" under the house, so a wrong sign shows up as a large odd number. |
| `Home_P` includes the heating rod and the car | The rod read 0 W during every probe so far. Check that `Home_P` steps up by the rod's `power` when it runs. The night log shows `SH1 P` (= `Home_P`) at about 8.4 kW while the car charges, so the car is very likely inside it. The page shows "other" = house − rod − car estimate unclamped, so a rod outside `Home_P` shows as a negative "other". |
| Heating rod scales: `temp1` and `ww1target` in tenths of °C (595 → 59.5 °C), `power` in W | Owner compares with the device display. |
| Heating rod `status` codes and any control endpoint (`/control.html?…`) | Only documented for other my-PV models. Needs the AC ELWA-E controls document. |
| `CO2Saving` unit (looks like grams) | Compare with the Kostal web UI. |

## Phase 0: make what exists correct

### 0.1 Isolate tests from real storage

- Add a Vitest setup file (register it in `vitest.config.ts` `setupFiles`) that sets `INTEGRATION_STORAGE_PATH` to a fresh temp directory per Vitest worker and removes it afterwards. `storage.ts` reads the variable on every call, so no production change is needed.
- Test first: a test that creates an instance through `IntegrationManager` and asserts the file under the temp path changed.
- **Done when:** `npx vitest run` leaves `.data/integrations.json` byte-identical (compare a checksum before and after).
- Ask the owner before cleaning the existing mock records and duplicate Kostal records out of `.data/integrations.json`. Get that answer before the 0.4 live check: startup would otherwise restore about 170 mock and 8 Kostal records.

### 0.2 Fix the daily stats

- In `kostal/adapter.ts`, request `Statistic:<Name>:Day` ids and map them. Add `homeFromBatteryTodayWh` (`EnergyHomeBat`).
- Add `solarTodayWh` = `EnergyPv1:Day + EnergyPv2:Day` and keep `yieldTodayWh` as inverter output.
- Remove the feed-in calculation and its widget row; the current formula is wrong (see Unverified). Set the field to `null` until it is confirmed.
- Leave CO2 out of the UI until its unit is confirmed.
- Replace the test fixture with the real sample above. Update `SolarWidget.tsx`'s local `EnergyStats` type to import the adapter's type instead of duplicating it.

### 0.3 Fix the power-flow mapping

- Request `devices:local:pv1` and `pv2` `P`; solar = their sum, tolerating a missing module.
- Add to `KostalState`: `homeFromPvW`, `homeFromBatteryW`, `homeFromGridW`, and `pvStringsW: number[]`.
- Document the sign conventions from the table above in `types.ts` (one comment each; they are the "why").
- Fixture: the real live sample above. Assert solar = 1425 W for it (the old formula gives 1380).

### 0.4 Restore integrations at server start

- Add `src/instrumentation.ts` exporting `register()`. Inside, only when `process.env.NEXT_RUNTIME === 'nodejs'`, dynamically import a module that imports `@/lib/integrations/adapters` and calls `IntegrationManager.initialize()`.
- Enable `experimental.instrumentationHook: true` in `next.config.mjs` (required in Next 14). `npm run dev` runs `next dev --turbo`; if `register()` does not fire, test without `--turbo` before changing the approach.
- Hold the manager, registry and event bus singletons on `globalThis` so instrumentation and route handlers share one instance. Verify this is needed and works; do not assume.
- **Done when:** after `npm run dev` with no browser open, `GET /api/integrations` shows the stored Kostal integration as `connected` with a `currentState`, and it survives a hot reload.

### 0.5 Make adapter-driven polling part of the contract

- Add an optional, typed `onStateUpdate` hook to `BaseAdapter` and remove the cast in `manager.ts`. Extract the Kostal polling loop (timer, failure counter, diagnostic threshold) into a small reusable helper that the second adapter composes.

**Phase 0 live check:** start the dev server, open `/`, confirm the Solar widget shows non-empty "Yield today" and a solar value equal to the inverter's PV input power.

## Phase 1: heating rod adapter (read-only)

- Files: `src/lib/integrations/adapters/mypv/{adapter,client,types,index}.ts`, tests in `tests/unit/integrations/mypv/`. Register in `adapters/index.ts`. Category `heating`.
- Config schema: `host` (same SSRF guard as Kostal), `pollIntervalMs` (default 10000, min 2000).
- `connect`: `GET /mypv_dev.jsn`; fail with a clear error unless `device` starts with `AC ELWA` or `AC THOR`. Then first poll.
- State (`MyPvState`): `powerW`, `boostPowerW`, `waterTempC`, `targetTempC`, `boostActive`, `blockActive`, `statusCode`, `controlState` (raw string), `surplusW`, `deviceModel`, `firmware`. Null for missing fields; reuse the `unavailableFields` pattern.
- `capabilities`: fetch only, no commands.
- Fixtures: the real `data.jsn` and `mypv_dev.jsn` samples above (serial number removed).
- **Done when:** adding the integration in `/integrations` with the rod's host shows it connected, and the state matches a manual `curl` of `data.jsn`.

## Phase 2: the `/energy` page

- Extract the SSE subscription from `SolarWidget.tsx` into `src/hooks/useIntegrationState.ts` (`useIntegrationState<T>(adapterId)` → `{state, status, stale, error}`), and make `SolarWidget` use it. With several instances of one adapter, the hook picks the connected one.
- New `src/app/energy/page.tsx` and `src/components/energy/`:
  - `EnergyFlow`: PV, battery, grid, house with direction and magnitude. House splits into "heating rod" and "everything else" (`Home_P − rod power`); the car is inside "everything else" until a wallbox reports.
  - `BatteryCard` (SoC, charge/discharge power), `HeatingRodCard` (power, water and target temperature, control state), `TodayCard` (yield, consumption by source, autarky, own-consumption rate).
  - A visible stale/offline state per device; a missing integration shows a link to `/integrations`, not an error.
- Add "Energy" to `NAV_LINKS` in `src/components/layout/AppNav.tsx`.
- Must work at 375 px width and in dark mode (project constitution).
- Tests: pure mapping functions (flow directions from signs, the house split) with unit tests; one component test per card for the empty and stale states.
- **Done when:** the page matches the Kostal web UI's live values within one poll, on desktop and phone width.

## Phase 3: history

- `kostal/logdata.ts`: `fetchLogData(host, session, begin, end)` and a pure `parseLogData(text)` returning rows `{t, pvW, batteryW, socPercent, homeFromBatteryW, homeFromPvW, homeFromGridW}`. Skip the header, tolerate `-`, ignore unknown columns.
- Settle the log column meanings under "Unverified" first.
- Expose through the adapter as a read method, and `GET /api/energy/history?date=YYYY-MM-DD` (Node runtime). Cache finished days on disk under `.data/`; never cache today.
- `HistoryChart` on `/energy`: stacked PV / battery / grid supply against house consumption, SoC on a second axis, day picker.
- The heating rod has no history source; leave it out and say so in the UI.
- Fixture: a trimmed real log (header plus about 20 rows).
- **Done when:** for a finished day, the integrated `DC1 P + DC2 P` is within 5 % of that day's `EnergyPv1 + EnergyPv2` (not `Yield`).
- **Done (2026-11-15):** superseded by the day store and backfill under "Current state"; week, month and year views read cached days.

## Phase 4: controls that live in the inverter (needs the owner's go-ahead)

Stop and ask before starting. Each write needs the owner's confirmation in the UI.

- Settle the two write-related items under "Unverified".
- `kostal/client.ts`: `readSettings`, `writeSettings`. Adapter `sendCommand` with exactly two actions, validated by Zod:
  - `setBatteryMinSoc` (5–100, step 5).
  - `setBatteryDischargeBlock` (weekday set plus time window → `Battery:TimeControl:Conf*` strings and `Battery:TimeControl:Enable`).
- After each write, read the value back and return it; surface a mismatch as an error.
- UI on `BatteryCard`: "Hold battery overnight" with the window (default 00:00–05:00, the car's charging window), a confirmation dialog showing the exact change, and the current device value.
- Never write `scb:modbus`, `Battery:Type`, `Battery:ExternControl*`, or anything not listed here.
- Tests mock `fetch` and assert the exact request body; add a test that unknown actions and out-of-range values are rejected before any request.

## Blocked tracks (ask the owner; do not start)

| Track | Needs |
|---|---|
| Tariff and cost display | Feed-in rate, Octopus day and night rates and the night window, heating cost per kWh. Plan: a static tariff config, no Octopus API. |
| Car (Porsche Taycan) | Decision on a smart wallbox. The only API is unofficial (`pyporscheconnectapi`, Python, may need a captcha) and its start/stop on a Taycan is unproven. If attempted: a time-boxed read-only spike, credentials entered by the owner into the app's integration form, never in chat or files. |
| Wallbox | Current charger model, and whether it is hardwired or on a CEE socket. Candidates: go-e Charger Gemini flex, Tinkerforge WARP3 Charger Smart (both switch between 1 and 3 phases, floor about 1.4 kW). |
| Viessmann | Controller type plate, the name of the 2008 unit, and what fails. The Vitoconnect has no local API; access would be the Viessmann cloud API with the owner's own sign-in. |
| Surplus automation / evcc | A smart wallbox and an always-on host. Design question: battery, heating rod and wallbox would all chase the same export, so their priority must be chosen. |

## Order of work

Phase 0 (0.1 first) → Phase 1 → Phase 2 → Phase 3. Stop after Phase 3 and report. Phase 4 and the blocked tracks start only on the owner's word.

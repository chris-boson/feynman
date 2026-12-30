# Spike: Porsche Taycan via Porsche Connect

Written 2026-11-15. Time-boxed, read-only.

Written before the first run against the real car; what has been confirmed since is under [Verified](#verified-against-the-real-car-2026-12-30-taycan-4s-model-year-2026). Each claim carries one of these tags:

- **[lib]**: read from the source of `pyporscheconnectapi` 0.2.11 (commit `dd13985`, 2026-11-14) or `ha-porscheconnect` 0.1.13 (`manifest.json` at commit `b4c5319`).
- **[reports]**: from user reports in those projects' issue trackers.
- **[inference]**: our own reasoning, not checked anywhere.
- **[verified against the real car]**: none yet. Rows get this tag once `scripts/porsche-check.ts` has run.

Sources:

- Library: https://github.com/CJNE/pyporscheconnectapi (`pyporscheconnectapi/const.py`, `oauth2.py`, `connection.py`, `vehicle.py`, `remote_services.py`)
- Home Assistant integration: https://github.com/CJNE/ha-porscheconnect (`custom_components/porscheconnect/__init__.py`, `const.py`, `config_flow.py`, `sensor.py`, `switch.py`, `button.py`, `translations/en.json`)
- Issue references: `ha#N` is https://github.com/CJNE/ha-porscheconnect/issues/N and `lib#N` is https://github.com/CJNE/pyporscheconnectapi/issues/N. Cited: ha#181, ha#313, ha#318, ha#319, ha#330, ha#451, ha#453, ha#466, lib#46, lib#63, lib#70.

## Verdict

| Question | Answer |
|---|---|
| Can we read the car? | Probably yes. SoC, range, plug state, charging state, charging power, target SoC and climatisation are all in the stored overview [lib]. Not yet confirmed on this account. |
| Can we control charging? | Partly, and not reliably enough to automate. Direct charging on/off and target SoC exist as commands and some Taycan owners report they work [reports]. On newer Taycans direct charging cannot be switched off unless a departure timer exists [reports]. `CHARGING_START` / `CHARGING_STOP` are listed, but no client implements them [lib]. |
| How fragile? | Very. The API is unofficial and impersonates the My Porsche Android app. Login broke from 2026-11-05 to 2026-11-14 (ha#466). There was a full API change in 2024-06 (lib#46), payload changes in 2025-05 (ha#313), and captcha waves (ha#330). Expect a break several times a year. |
| Next step for the owner | Run the check script once (see [Owner: run the check](#owner-run-the-check)). |

## Update 2026-12-30

Rechecked against the library and issue tracker.

- 0.2.11 is still the latest library release and our login constants match it [lib].
- Porsche often asks for a captcha on a fresh login, so the check script now lets the owner answer it.
- One open report of `401` on the vehicle list after a successful login, on a 2022 Cayenne E-Hybrid (ha#485, 2026-12-27) [reports].
- Target changes: on a Cayenne S Electric the command was accepted and then failed (ha#484, 2026-12-25). On a Taycan, one owner's changes were ignored until "instant charging" was turned off (ha#319) [reports].
- Newer payloads carry the power in `chargingPowerkW` and leave `chargingPower` at 0 (ha#472) [reports]; the adapter reads both.
- The owner already charges at a fixed 4 kW and switches charging by moving the target in the Porsche app. That removes the "wallbox current" objection below, and the API's target change works on this car (below).

### Verified against the real car, 2026-12-30 (Taycan 4S, model year 2026)

- Login and stored overview work. `expires_in` is 3600 s, with a refresh token.
- `CHARGING_PROFILES` is disabled; the target is in `CHARGING_SETTINGS.targetSoc` and `CHARGING_SUMMARY.targetSoC`.
- Offered: `CHARGING_SETTINGS_EDIT`, `DEPARTURES_EDIT`, `DIRECT_CHARGING_START`/`STOP`, `CHARGING_STOP`. `CHARGING_START` was disabled while charging was complete.
- `CHARGING_SETTINGS_EDIT` from 50 to 55 % was `PERFORMED` after 9 s and showed up in the stored overview and the Porsche app.
- The status then became `CHARGING_PAUSED`, with a night-only schedule set in the car (mode `CYCLIC_DEPARTURE`). Whether a target change starts and stops charging without that schedule is not observed yet.

## Auth flow (Porsche ID)

Porsche ID is Auth0 at `identity.porsche.com`. The app uses an OAuth 2 authorization-code flow with PKCE (S256), driven like a browser through Auth0's "identifier first" Universal Login [lib `oauth2.py`]:

1. `GET /authorize` with `response_type=code`, the app's `client_id`, `redirect_uri=https://security.porsche.com/auth/en-GB/app/callback`, `audience=https://api.porsche.com`, a fixed scope list (including `offline_access`), and the PKCE challenge. Auth0 answers `302`. If it still has a session, the `Location` already carries `code=`; otherwise it carries a `state` for the login form [lib].
2. `POST /u/login/identifier?state=…` with the e-mail (form-encoded). `401` means unknown user. `400` means **captcha**: the page carries an SVG captcha [lib].
3. `POST /u/login/password?state=…` with e-mail and password. `400` means wrong password; otherwise `302` to `/authorize/resume?state=…` [lib].
4. The library waits 2.5 s, then follows the redirects manually until a `Location` carries `code=`. The final hop goes to the app's callback URL and is never requested [lib]. Auth0 may interleave `/u/passkey-enrollment`; the library declines it with a form POST (`action=abort-passkey-enrollment`) [lib].
5. `POST /oauth/token` with `grant_type=authorization_code`, the code and the PKCE verifier returns `access_token`, `refresh_token` and `expires_in` [lib].
6. All API calls send `Authorization: Bearer …`, `User-Agent: de.porsche.one/21.26.46-row+195601 (android)` and `X-Client-ID: 41843fb4-…` [lib `const.py`].

The client ID, X-Client-ID, redirect URI and user agent are the Android app's own public identifiers, copied from the library. They are not personal secrets, but Porsche rotates them: on 2026-11-05 it removed the old `my-porsche-app://auth0/callback` redirect, so `/authorize` returned `403 Callback URL mismatch` until the library switched to the HTTPS callback on 2026-11-14 [reports ha#466, lib `ce8bc48`].

Auth0 ties steps 1–4 together with session cookies. Node's `fetch` has no cookie jar, so `auth.ts` keeps a minimal one in memory and uses `redirect: 'manual'` throughout [inference: needed for parity with `httpx.AsyncClient`, which keeps cookies].

### Token lifetime and refresh

- The access-token lifetime is whatever `expires_in` says. The library refreshes 60 s before expiry with `grant_type=refresh_token` [lib]. We do not know the actual value yet; the check script prints it.
- A `403` on refresh means the refresh token is dead, and the library falls back to a full login [lib]. Refresh tokens were reported usable more than 12 h later (lib#46, comment from 2024-07-10) [reports]. During the 2026-11 break, stored refresh tokens were rejected as well [reports ha#466].
- **Our adapter keeps tokens in memory only.** Every dev-server restart, hot reload of the manager, or new `connect()` is a full password login. This is the adapter's main operational weakness, because frequent logins are what triggers captchas [inference]. Persisting the refresh token (for example a `0600` file under `.data/`, git-ignored) would fix it, but that file is a credential. The owner decides; it is not built.

### Captcha and MFA risk

- Captcha: Auth0 can demand one at the identifier step. There have been waves where every login got one (ha#330, 2025-08; lib#70) [reports]. Home Assistant shows the image to the user and resubmits [lib HA `config_flow.py` `async_step_captcha`]. **Our adapter stops** with `UNAUTHORIZED`, `details.reason = 'captcha_required'`. It latches, so no later poll retries the password, and it tells the owner to sign in once on porsche.com or in the app, then reconnect.
- MFA / 2FA: the library has no code for a one-time-code step [lib]. If the Porsche ID has 2FA enabled, the login most likely lands on an unhandled page, which our adapter reports as `login_flow_changed` [inference].
- Passkey enrolment screen: we stop with `passkey_enrollment` instead of porting the library's decline POST, because that POST submits a choice on the account. If this screen shows up on every login, porting the decline is the decision to revisit.
- Account lock: HTTP `423` is mapped to `ACCOUNT_LOCKED` by the library [lib `exceptions.py`]. We stop with `account_locked`.

All login stops are non-recoverable and latched until the next explicit `connect()`, so a broken login never re-posts the password every poll.

## Rate limits and polling

- Polling more often than about every 30 minutes earns `429 Too Many Requests` after a few hours. The maintainer settled on 32-minute polls, with on-demand reads in between still working (lib#46, comments from 2024-08-07 and 2024-09-30) [reports]. One user polls every 5 minutes and sees occasional 429s (ha#318) [reports]. 429s historically came without `Retry-After` [reports lib#46]. On 2026-11-14 an identity response carried `x-ratelimit-remaining` around 1400/1500 (ha#466) [reports].
- The library now retries 429/502/503/504 up to three times with backoff [lib `connection.py`, `47a7da9`]. We do not retry inside a poll: a 32-minute poller simply tries again next tick. One exception: on a 401 the client invalidates the token and retries once.
- The Home Assistant default is 1920 s = 32 min [lib `const.py` `DEFAULT_SCAN_INTERVAL`].

**Our default: 32 minutes; schema minimum 15 minutes.** 32 min is the only interval with a long, stable track record. 15 min stays available for a summer afternoon when the owner wants fresher charging state, with the 429 risk documented above. The poller's error threshold is ⌈60 s / interval⌉ = 1, so one failed poll shows as an error immediately, which is right at this cadence.

### Car wake-up and 12 V battery

- There are two reads. The **stored overview** (`GET /connect/v1/vehicles/{vin}?mf=…`) returns Porsche's cached copy. The **current overview** adds `&wakeUpJob=<uuid>` and asks the car to wake up and report [lib `vehicle.py`]. Home Assistant polls only the stored overview; the current one sits behind a button [lib HA `__init__.py`, `button.py`].
- A sleeping car refuses the wake-up with `400` / `errorCode 41A02` (`wakeUpNotExecutable`), after about 2 minutes and a 504 [reports ha#451]. The cache is fresh while the car is awake (driving, just unlocked, about the first hour of charging) and goes stale once it sleeps, for example a few hours into an overnight charge [reports ha#451].
- **Our adapter only ever reads the stored overview.** There is a test that no request carries `wakeUpJob` and that the vehicle API only sees `GET`. We found no reports of 12 V drain from stored-overview polling. Since it does not reach the car, it should not cost the 12 V battery anything [inference]. Commands do wake the car, which is one more reason not to automate them at high frequency [inference].
- Consequence: SoC and charging state can be hours old while the adapter is "connected". `vehicleReportedAt` (`GLOBAL_TIMESTAMP`) is exposed so the UI can show the data's age.

## Readable values

From the stored overview. `measurements[]` entries are `{key, status: {isEnabled}, value: {…}}`; entries with `isEnabled: false` carry no value [lib `vehicle.py`].

| Want | Measurement → field | Adapter field | Source |
|---|---|---|---|
| SoC | `BATTERY_LEVEL.percent` | `socPercent` | [lib] |
| Electric range | `E_RANGE.kilometers` | `electricRangeKm` | [lib] |
| Charging state | `CHARGING_SUMMARY.status`: `CHARGING`, `INSTANT_CHARGING`, `INITIALISING`, `NOT_CHARGING`, `CHARGING_COMPLETED`, `CHARGING_ERROR`, `CHARGING_STOPPED`, `NOT_PLUGGED`, `OFF` | `chargingStatus` (raw), `charging` | [lib HA translations] |
| Plugged in | No dedicated field since 2025-05 (`BATTERY_CHARGING_STATE` disappeared, ha#313). Derived: `NOT_PLUGGED` → false; charging, completed, not-charging or error → true; `OFF` and unknown values → null. | `pluggedIn` | [reports] + [inference] |
| Charging power | `CHARGING_RATE.chargingPower`, in **kW** (6.45 in a Taycan sample) | `chargingPowerKw` | [lib HA `sensor.py`], [reports ha#313] |
| Charging rate | `CHARGING_RATE.chargingRate`, km per minute | not mapped | [lib] |
| Charging ends | `CHARGING_SUMMARY.targetDateTimeWithOffset` (only while charging) | `chargingEndsAt` | [lib], [reports ha#313] |
| Target SoC | Newer cars: `CHARGING_SUMMARY.targetSoC`. Profile cars: `CHARGING_SUMMARY.chargingProfile.minSoC`. Departure cars: `CHARGING_SETTINGS.targetSoc`. | `targetSocPercent` | [lib], [reports ha#313] |
| Charging mode | `CHARGING_SUMMARY.mode`: `DIRECT`, `PROFILE`, `SINGLE_DEPARTURE`, `CYCLIC_DEPARTURE` | `chargingMode`, `directChargingActive` | [lib], [reports ha#313] |
| Charging profiles | `CHARGING_PROFILES.list[]` with `id`, `isEnabled`, `minSoc` (older cars). Time-window fields not known. | `activeChargingProfile` (id, minSoc) | [lib `remote_services.py`] |
| Timers / departures | `TIMERS`, `DEPARTURES` | not mapped (shape unknown) | [lib] |
| Climatisation | `HVAC_SUMMARY.status` (`HEATING`/`COOLING`/`ON` = on), `targetTemperature` in kelvin | `climatisationActive`, `climatisationTargetC` | [lib] |
| Data age | `GLOBAL_TIMESTAMP.timestamp` | `vehicleReportedAt` | [lib] |
| Remote access / privacy | `REMOTE_ACCESS_AUTHORIZATION.isEnabled`, `GLOBAL_PRIVACY_MODE.isEnabled` | `remoteAccessEnabled`, `privacyMode` | [lib] |

The library replaces a missing target SoC with 100 during direct charging. Users report that this is wrong on newer Taycans (ha#313), so we leave it null. GPS, locks, doors, tyres and mileage are not requested. The VIN and the car's custom name never enter adapter state.

## Commands (only the target level is implemented, in `target-control.ts`, for the check script)

All commands are `POST /connect/v1/vehicles/{vin}/commands` with `{"key": …, "payload": {…}}`. Accepted commands return a status id, which the library polls at `GET …/commands/{id}` for up to 240 s until `PERFORMED` or `ERROR` [lib `remote_services.py`]. Commands go to the car, so they wake it [inference].

| Command | What the library sends | Taycan reports |
|---|---|---|
| Direct charging on/off | `DIRECT_CHARGING_START` / `DIRECT_CHARGING_STOP`, payload `{"spin": null}` | Broken in 2023 and again in 2024-06 (ha#181), working on a Taycan MY2025 after the 2025-05 fix (ha#313) [reports]. On newer Taycans, direct charging only means "ignore departure timers". With no departure scheduled, mode is always `DIRECT` and cannot be switched off (ha#313) [reports]. |
| Start/stop charging | `CHARGING_START` / `CHARGING_STOP` exist in the command list [lib `const.py`] | No method in the library, payload unknown, no reports. **Unknown.** |
| Target SoC | Newer cars with departures: `CHARGING_SETTINGS_EDIT` `{"targetSoc": 25–100, "spin": null}`. Older cars: `CHARGING_PROFILES_EDIT` with the whole profile list and the active profile's `minSoc` changed. | CLI change worked on a Taycan MY2025 (ha#313). Ignored when a location-based profile (e.g. "Home") is active instead of "General" (ha#319). Not reflected while "instant charging" is on (ha#319) [reports]. |
| Charging profile / timers | `CHARGING_PROFILES_EDIT`, `TIMERS_EDIT`, `DEPARTURES_EDIT` | Profile time windows are not modelled by the library; the maintainer says profile support is not developed (ha#319) [reports]. |
| Climatisation | `REMOTE_CLIMATIZER_START` / `STOP` with target temperature in K | Implemented in the library and exposed as an HA climate entity since 2026-11 [lib]. We did not look for Taycan reports. |

`scripts/porsche-check.ts` asks the stored-overview GET for these command keys with `cf=…`. That only lists which of them this car exposes and whether they are enabled; nothing is executed.

### What this means for solar charging [inference]

- The wallbox is not smart, so the only lever is the car. Over this API that means on/off or a target SoC, never a current limit. A Taycan on a 3-phase wallbox draws at least about 4 kW (6 A × 3 × 230 V) and usually the wallbox's fixed current, up to 11 kW. The Kostal tops out at 7 kVA. "Charge on surplus" through the car would still import most of the energy unless the wallbox's fixed current is set low.
- The least-bad lever looks like target SoC: a low base target, raised when there is surplus and lowered again afterwards. It depends on profile behaviour (ha#319), each change wakes the car, and the rate limit allows a decision about every 30 minutes. Toggling direct charging only helps if a departure timer holds charging back by default.
- This agrees with the plan's existing decision that real surplus charging needs a smart wallbox.

## The adapter

`src/lib/integrations/adapters/porsche/`:

- `types.ts`: Zod config, app identity constants, `PorscheState`.
- `auth.ts`: `PorscheSession`: PKCE login, in-memory cookie jar and token, single-flight refresh, login latch. Error messages never contain the e-mail, password, tokens, response bodies or URLs.
- `target-control.ts`, `target-test.ts`: the target-level command and the test that restores it. The adapter does not use them.
- `client.ts`: `PorscheClient`: GET-only, stored overview only, fixed measurement list, `Accept-Encoding: gzip, deflate` (the API has sent invalid zstd, ha#453), no VIN in error messages.
- `adapter.ts`: `PorscheAdapter` (id `porsche`, category `vehicle`, `canSendCommands: false`) on `createPoller`, plus the pure `mapPorscheOverview`.
- `index.ts`: exports, plus `porscheCredentialsFromEnv`.

Credentials: the config schema accepts `email` and `password`, but both are optional. When either is missing, `connect()` reads `PORSCHE_EMAIL` / `PORSCHE_PASSWORD` from the server environment. **Wiring note for the main session:** the integration storage writes instance config to a JSON file, so store the instance with an empty config and let the environment supply the credentials. `vin` is only needed if the account has several cars.

Every field is nullable, and `unavailableFields` lists the null ones. `fieldMappingVerified: false` stays until the mapping has been compared with the real car.

Tests (`tests/unit/integrations/porsche/`, Node environment, fake `fetch`) cover the full login sequence, cookie carry-over, PKCE, refresh, the login latch for each obstacle, no secrets in errors or logs, GET-only and no `wakeUpJob`, the 32-minute cadence, vehicle selection and both payload generations. The fixtures are shaped from the library source and the payloads quoted in ha#313, with placeholder VIN, names and tokens.

## Owner: run the check

`npx vite-node scripts/porsche-check.ts` asks for the Porsche ID in the terminal (the password is not shown), keeps it in memory only, and stays open so that one login covers everything:

1. It logs in. If Porsche shows a captcha, the picture opens in the browser and the owner types the answer, once. If Porsche offers a passkey, it asks before skipping it.
2. It prints a report: field names, charging profiles, offered commands and mapped values. No VIN, name, token or credentials, so it can be shared. Nothing is sent to the car.
3. At the menu, `r` reads again `l <percent>` changes the target, checks that Porsche reports it and puts the old one back (the car need not charge), and `t <percent>` runs the target test. Both start only after typing `go`.

The target test needs the car charging and a test target below its battery level (25 % is the minimum). It lowers the target, reads every 30 s for up to 5 minutes until charging stops, restores the old target, and watches for charging to resume. It restores after errors and after Ctrl-C too. If it cannot confirm the restore, it says which value to set in the Porsche app. Closing the window or the Mac going to sleep during the test skips the restore.

If it stops with `login_flow_changed`, check the library's issue tracker before trying again.

After a successful run, tag the confirmed rows above as verified against the real car, note the real `expires_in`, and set `fieldMappingVerified` once the mapped values match the app.

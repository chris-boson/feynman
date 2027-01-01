# Feynman

A single page that shows this house's energy: solar, battery, grid, house, heating rod and (estimated) car. Runs on a laptop on the home LAN, read-only against the devices.

## Run

```bash
npm install
cp feynman.config.example.json feynman.config.json   # then set the device hosts
npm run dev                                          # http://localhost:3034
```

`feynman.config.json` is git-ignored. It holds one block per device (keyed by adapter id) and the owner settings (`car.minChargeW`, `car.detectAboveW`, `house.baseLoadW`). `FEYNMAN_CONFIG` overrides its path.

History is cached per finished day in `.data/energy-days-v1/` (`FEYNMAN_DATA_DIR` overrides `.data`). On first start the server works back through the inverter's log in the background, one week per download; the history panel says how far back it has got.

## On the iPhone

`ios/` is a native app with a Home Screen and Lock Screen widget. It reads the inverter and heating rod directly over the home Wi-Fi, so no computer has to run. Away from home it shows the last values, unless the phone has a VPN into the home network.

1. In Xcode, open Settings, then Accounts, and sign in with an Apple account.
2. Connect the iPhone by cable and turn on Developer Mode under Settings, Privacy & Security.
3. Open `ios/Feynman.xcodeproj` and choose your team for both targets under Signing & Capabilities. To keep the team out of git, put `DEVELOPMENT_TEAM = <team id>` in `ios/Config/Local.xcconfig` instead.
4. To fill in the device addresses and password, copy `feynman.config.json` into `ios/App/`. Git ignores it there too, but the built app contains it, so don't share that build. Without it, enter them in the app's settings. That copy can also have a `"prices"` block for the cost and savings: `{"tariffs": [{"perKWh": 0.4, "isEstimate": true}, {"from": "2026-01-01", "perKWh": 0.35, "night": {"perKWh": 0.2, "fromHour": 0, "untilHour": 6}, "perMonth": 10, "isEstimate": false}], "feedInPerKWh": 0.1}`.
5. Choose the iPhone and press Run. Allow local network access when the app asks.

The statistics below the live values come from the inverter's own five-minute log. The app copies it to the phone week by week while it is open. If the web version already has a day cache, `node ios/bundle-history.mjs .data/energy-days-v1` packs it into the next build to save that download. It is private data: git ignores the file, but the built app contains it.

The Air tab shows an Awair monitor. Its local interface has to be switched on once in the Awair Home app; the app then finds it in the home network by itself.

The Blinds tab controls slatted blinds through a Warema WMS WebControl pro hub. It appears when the config copy in `ios/App/` has a `"warema": { "host": "…" }` block under `"devices"`, or when you enter the address in the settings. A blind moves only when you tap a button. The tab opens with the last known positions and can be used at once, while it asks the hub for the current ones. "Copy hub log" shows how long each answer took. Below the controls, the blinds' weather station shows wind, light, rain and temperature, now and over time. The app keeps its own copy, because the hub forgets after about a year. This needs `ios/App/weather.json`, which `ios/bundle-weather.mjs` writes and Git ignores.

The Network tab shows which devices answer, how quickly, and whether a problem is the router, the internet or a device. It only opens connections and sends nothing. The internet check uses Wi-Fi, never the phone's own mobile data. If the router doesn't have the first address of the network, enter it in the settings. With the password of a TP-Link LTE router (written for the TL-MR100), it also shows the mobile signal and the data use, by device if the router counts it. The app signs in, reads and signs out again when the tab opens or is pulled down. It never changes a setting, and it stays out while someone else is signed in.

The Energy tab can show a Porsche after you sign in with your Porsche ID in the app's settings. It reads Porsche's stored copy about every half hour, which doesn't wake the car. It changes the charging target only after you confirm it. The interface is unofficial and can break. The app keeps the sign-in in the keychain, and never the password.

With a free Apple account the app stops opening after 7 days and has to be installed again. iOS decides when the widget refreshes, usually every 15 to 60 minutes, so it shows the time of its values and has a refresh button.

`swift test --package-path ios/FeynmanCore` runs the tests. The `iOS app` workflow also builds the app and runs it against simulated devices.

## Backup to Google Drive

A small script in your own Google account saves the past air values every day and takes the energy history from the iPhone app. Setup: [drive-backup/README.md](drive-backup/README.md).

## Endpoints

| Path | What |
|---|---|
| `/` | The energy page |
| `GET /api/snapshot` | Latest state of every device, owner settings |
| `GET /api/stream` | SSE: `snapshot` on connect, then `device` per change |
| `GET /api/energy/history?date=YYYY-MM-DD` | One day of the inverter's 5-minute log, with totals |
| `GET /api/energy/days?from=&to=` | Cached per-day totals, the earliest log day, backfill progress |

## Adding a device

1. An adapter folder under `src/lib/integrations/adapters/<id>/` extending `BaseAdapter` (Zod config schema, `connect`, `fetchState`, push states through `onStateUpdate`; `createPoller` does the timer).
2. One line in `src/lib/integrations/adapters/index.ts`.
3. One block under `"devices"` in `feynman.config.json`.

## Checks

```bash
npx vitest run && npx tsc --noEmit && npm run lint
```

Tests never touch the LAN or the real config/cache (see `tests/setup/isolate.ts`). Device facts and decisions: `docs/home-energy-plan.md`.

## License

MIT

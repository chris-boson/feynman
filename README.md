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

## On the phone

The computer has to be on, awake and on the home LAN. [Tailscale](https://tailscale.com/download) gives your own devices a private HTTPS address for the page that also works away from home.

1. Install Tailscale on the computer and the phone, signed in to the same account.
2. On the computer, run `npm run build` and `npm start` (from a shell, so macOS lets it reach the devices).
3. In another terminal, run `tailscale serve --bg 3034`. The first run may ask you to turn on HTTPS. It prints the address, such as `https://<computer>.<tailnet>.ts.net`, and keeps working after a reboot; `npm start` has to be started again.
4. Open the address in Safari, tap Share, then "Add to Home Screen".

The page and its API have no login. Don't use `tailscale funnel`, router port forwarding or another public tunnel. `tailscale serve reset` stops sharing.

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

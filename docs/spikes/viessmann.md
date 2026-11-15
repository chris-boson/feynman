# Spike: Viessmann heating without the cloud

Written 2026-11-15. Nothing here has been tested against the owner's boiler: no device was probed and no account was used. **Source** means a page states it (the URL is given). **Inference** means it is our reading and is not backed by a source.

## Result in one paragraph

Build a small **ESP32 Optolink bridge** running **ESPHome** with the `vitohome` component, and let the app read it over ESPHome's built-in **`web_server` REST API** (plain HTTP JSON, so no new dependency). The bridge runs on its own, so the laptop can sleep. It costs roughly €25–40 in parts if the owner (or a friend) can solder; no ready-made ESP32 Optolink adapter with a price was found. **The owner has to decide first:** the boiler has a single Optolink port, so the Vitoconnect is unplugged while the bridge is on it, and the ViCare app stops working. If the ViCare app must keep working, the alternative is a Raspberry Pi with `optolink-splitter` (always-on Pi, MQTT, KW plus Vitoconnect untested). That route is designed here but not built. A read-only adapter for the ESP32 route is in `src/lib/integrations/adapters/viessmann/` and is **untested against hardware**.

**Before buying anything**, the owner reads the controller's type plate (see the checklist). It settles which protocol the controller speaks (KW or P300) and which datapoint addresses the bridge needs.

## 1. Can a Vitoconnect be read locally?

**No documented way. Treat our working assumption as confirmed for practical purposes, with one undocumented exception on the OPTO2.**

- Source: the Vitoconnect product page describes only the cloud path. It connects "über Optolink-Schnittstelle mit der Kesselkreisregelung" and "über WLAN mit dem DSL-Router", and needs outbound ports 80/443, 123 (NTP) and 8883 (MQTT). It says nothing about a local API. <https://www.viessmann.de/de/produkte/steuerung-und-konnektivitaet/vitoconnect.html>
- Source: PyViCare (the library behind Home Assistant's ViCare integration) talks only to the cloud API, and closed the request for local access as out of scope ("PyViCare is a client for the ViCare cloud API", 2026-10-06). <https://github.com/openviess/PyViCare/issues/251>
- Source, undocumented: in the same issue (March 2022), a user found a web page on a **Vitoconnect OPTO2** (firmware 2.47.0.0) at `http://vitoconnect.local/cgi-bin/eebus.cgi` (user `admin`, password = the WPA2 key on the sticker) for enabling EEBus. A user with an **OPTO1** could not open that page. After pairing with a "GridBox", the OPTO2 user saw heat-pump energy values through a WebSocket at `/ws`. The EEBus connection itself failed for them. No boiler temperatures appear in what was posted. <https://github.com/openviess/PyViCare/issues/251>
- A Viessmann community thread titled "Local connection to VitoConnect" is reported by search snippets to contain a staff answer that no local connection is planned. We could not read it (HTTP 403). <https://community.viessmann.de/t5/The-Viessmann-API/Local-connection-to-VitoConnect/m-p/307457>
- Current models (source: product page above): the page lists the Vitoconnect for Optolink controllers (download titles name "Vitoconnect OPTO2") and the **Vitoconnect OT2** for OpenTherm boilers built after October 2017 (Vitodens 1xx-W, 050-W). It describes no local API for either. OT2 does not apply to a 2008 Vitotronic.
- Inference: the EEBus/WebSocket path is aimed at energy management for heat pumps, requires an OPTO2, is undocumented and unstable across firmware, and is not a basis for reading a 2008 boiler. The LAN scan finding no Viessmann interface is consistent with this (an OPTO1 has no such page at all).

## 2. Local access through the Optolink port

Every local route reads the controller's Optolink infrared service port, the same port the Vitoconnect uses.

Protocol background (source: openv wiki, <https://github.com/openv/openv/wiki> and the device table <https://github.com/openv/openv/wiki/Ger%C3%A4te>): controllers speak **GWG**, **KW (VS1)** or **300 (P300/VS2)**. Each family has a two-byte device ID at address `0xF8`. Typical floor-standing Vitotronic controllers of the 2005–2010 era are listed as KW only: Vitotronic 200 KW1 (`2094`) and KW2 (`2098`), Vitotronic 300 KW3 (`209C`) and GW2 (`20A5`), Vitotronic 100 KC2 (`2091`). The Vitotronic 200 KO1B/KO2B (`209F`) and the Vitodens controllers with HO1 are listed as "300,KW", so they speak both. **Inference:** a 2008 floor-standing boiler is most likely KW only; a 2008 wall-hung Vitodens most likely speaks both.

### Comparison

| | **ESP32 + ESPHome (`vitohome`)** (recommended) | ESP32 + ESPHome (`optolink`, j0ta29 fork) | Raspberry Pi + `vcontrold` | Raspberry Pi + `optolink-splitter` | Raspberry Pi + `optolink-bridge` |
|---|---|---|---|---|---|
| Hardware | ESP32 board + Optolink IR head on its UART | same | Pi + Optolink head (USB or GPIO circuit) | Pi + Optolink head; for Vitoconnect parallel also a USB-TTL adapter (CP2102) | Pi + Optolink head + USB-TTL adapter (CP2102) |
| Approx. price (estimate, see shopping list) | €25–40 DIY | €25–40 DIY | €60–100 (Pi, PSU, card) + head | same as vcontrold + ~€5 CP2102 | same as splitter |
| Vitoconnect stays connected | No (single port) | No | No | **Yes** (OPTO1 needs a start order, OPTO2 reconnects by itself) | **Yes, required** |
| KW (2008-era) | Yes; "confirmed on a VScotHO1" (a dual-protocol controller) | `protocol` accepts `P300` or `KW` | Yes (the openv pages read do not say; the `viessmann-optolink2mqtt` README states vcontrold implements VS1 and VS2) | Yes since v1.8 (`vs1protocol = True`), but "with VS1/KW … probably Vitoconnect might not work" | Not stated (README targets VS2) |
| P300 | Yes (default) | Yes | Yes | Yes | Yes |
| Read / write | Both; README warns about EEPROM wear, do not automate writes | Both; review found write-path bugs | Both (e.g. `settempWW`) | Both (`write;0x6300;1;45`, MQTT `/set`) | Read; forwards traffic 1:1 and can inject reads. "Cannot write" comes from an unverified summary of the README's unread part |
| Interface for this app | **HTTP JSON** (`GET /sensor/<name>`), SSE at `/events` | HTTP JSON | ASCII over a TCP socket (telnet style) | MQTT + raw TCP socket (`read;0x0800;2;0.1;true` → `1;2048;8.2`) | MQTT |
| Fits this app without a new dependency | **Yes** (`fetch`) | Yes | Needs Node `net` and a line protocol | MQTT needs a client library and a broker; TCP needs `net` | No (MQTT) |
| Always-on computer | **No** (the ESP is the always-on part) | No | Yes (Pi) | Yes (Pi) + MQTT broker | Yes (Pi) + MQTT broker |
| Maintenance | Very active; last commit 2026-11-15; GPL-3.0; needs ESPHome ≥ 2026.9.0 | Upstream PR closed unmerged; last component commit 2026-04-19 | Mature, slow-moving | Active | Active |

Sources: `vitohome` <https://github.com/SoulSolistice/esphome_vitohome>; j0ta29 fork <https://github.com/j0ta29/esphome/tree/optolink> (component `__init__.py`: `cv.one_of("P300", "KW")`, VitoWiFi 1.1.2) and the closed PR <https://github.com/esphome/esphome/pull/4453>; VitoWiFi (the library under it: "VS1 (KW) and VS2 (P300) support. The older GWG protocol is also supported.") <https://github.com/bertmelis/VitoWiFi>; vcontrold <https://github.com/openv/vcontrold> and <https://github.com/openv/openv/wiki/vcontrold>; optolink-splitter <https://github.com/philippoo66/optolink-splitter>; optolink-bridge <https://github.com/kristian/optolink-bridge>; ESPHome REST API <https://esphome.io/web-api/>.

Also seen, not suitable here: `optov` (<https://github.com/gismo2004/optov>) supports P300 and KW (KW "reported working by a user" on a Vitotronic 200 KW2), but the datapoints live in a Home Assistant integration; the ESP only relays bytes, so there is nothing for this app to read. `viessmann-optolink2mqtt` (<https://github.com/f18m/viessmann-optolink2mqtt>) is MQTT only and has no Vitoconnect support.

### Why the ESP32 route

The owner's constraints decide it. Each candidate either meets them or does not:

- **Laptop not always on:** only the ESP routes avoid a second always-on computer.
- **No new dependency in the app:** only ESPHome's REST API is plain `fetch`.
- **Vitoconnect keeps working:** only the Pi splitter/bridge routes, and for KW controllers even that is untested.

The Vitoconnect "doesn't quite work" today and the owner prefers not to rely on the cloud, so giving it up costs little. If the owner disagrees, take the splitter route (section 2b).

**Why `vitohome` over the j0ta29 fork:** both expose standard ESPHome entities, so the app does not care which one runs. `vitohome` is a normal `external_components` source and is maintained; the fork is a whole ESPHome tree whose upstream PR was closed. The adapter is written against the REST API, not against either component, so they can be swapped.

### 2a. Bridge contract (what the ESPHome YAML must provide)

The adapter reads exactly these entities with `GET http://<bridge>/<domain>/<name>`. Names are lower-case snake_case so they resolve the same under ESPHome's older object-id URLs and the newer name-based URLs. Units must be as listed.

| App field | Entity | Unit / values |
|---|---|---|
| `boilerTempC` | `sensor/boiler_temperature` | °C |
| `hotWaterTempC` | `sensor/hot_water_temperature` | °C |
| `outsideTempC` | `sensor/outside_temperature` | °C |
| `burnerOn` | `binary_sensor/burner_active` | on/off |
| `modulationPercent` | `sensor/burner_modulation` | % (omit for single-stage burners) |
| `burnerHours` | `sensor/burner_hours` | h |
| `burnerStarts` | `sensor/burner_starts` | count |
| `operatingMode` | `text_sensor/operating_mode` | free text, e.g. `heating_and_dhw` |
| `flowTempC` | `sensor/heating_flow_temperature` | °C, heating circuit 1 |
| `pumpOn` | `binary_sensor/heating_pump_active` | on/off, heating circuit 1 pump |

An entity the bridge does not define answers 404 (source: ESPHome `web_server.cpp`, `handle_sensor_request` ends in `request->send(404)` when no sensor matches; the same for `binary_sensor` and `text_sensor` is inferred, not read). The adapter then reports that field as `null` and lists it in `unavailableFields`. If none of them exist, connecting fails with a message listing the expected names.

YAML outline (the `external_components` block and the UART settings are quoted from the `vitohome` README; the datapoint entries are not written here because their addresses depend on the controller's device ID and must come from the `vitohome` docs and the openv address lists for that ID):

```yaml
external_components:
  - source:
      type: git
      url: https://github.com/SoulSolistice/esphome_vitohome
      ref: main
    components: [vitohome]

uart:
  baud_rate: 4800
  data_bits: 8
  parity: EVEN
  stop_bits: 2
  # tx_pin / rx_pin: the pins the Optolink head is wired to

web_server:
  port: 80
  # auth: see open questions; leave off on the home LAN for the first test

# vitohome: protocol KW or P300 per the type plate
# sensors / binary_sensors / text_sensor with the names in the table above
```

### 2b. Alternative if the Vitoconnect must stay: Pi + optolink-splitter (design only)

- Hardware: Raspberry Pi (any with two UARTs, Pi 3 or newer), Optolink head on one port, CP2102 USB-TTL adapter (jumper at 3.3 V, RX/TX crossed) to the Vitoconnect on the other. OPTO1: start the splitter, wait for "awaiting VS2…", then power the OPTO1. OPTO2 reconnects by itself. Source: splitter README.
- If the owner's Vitoconnect is an OPTO1, its supplied USB Optolink cable (source: openv wiki, Vitoconnect 100 Opto-1 page) could serve as the Optolink head here. Inference: it cannot be used with an ESP32, because it has its own USB serial chip (a Home Assistant community post reports the same).
- Interface for the app: the splitter's TCP socket (`read;<addr>;<len>;<scale>;<signed>`) can be spoken with Node's built-in `net`, so no dependency is strictly needed, but it is a custom line protocol and polling raw addresses. MQTT would need a client library and a broker. **Not built:** this needs a new interface style and the task said to stop at the design in that case.
- Risk: the splitter README itself says KW plus Vitoconnect is untested and "probably … might not work".

## 3. Cloud fallback: Viessmann API

Do not use unless the local route fails. Nothing was signed in or created for this spike.

- **What it needs** (sources: PyViCare README <https://github.com/openviess/PyViCare>, Home Assistant docs <https://www.home-assistant.io/integrations/vicare/>): the owner signs in to the developer portal with the ViCare account, creates a client and copies the **client ID** (no secret; OAuth2 authorization code with **PKCE**, scope `IoT User`, auth URL `https://iam.viessmann-climatesolutions.com/idp/v3/authorize`, token URL `…/idp/v3/token`). A new client "may take up to an hour" to become active. The owner then does one browser sign-in to authorize the app. Token lifetimes and whether `offline_access` is needed were not found.
- **Free tier** (source: developer FAQ <https://developer.viessmann-climatesolutions.com/start/faq.html>): Basic plan is "free and unlimited in time", covers "Remote Monitoring, Remote Control, Device Status and Statistics", and has a sliding limit of **1450 calls per 24 h**. Home Assistant's docs add **120 calls per 10 minutes** and a **24-hour block** when exceeded. The pricing page reserves the right to change free limits. Inference: one features call per poll at 60 s is 1440 calls/day, right at the limit, so poll no faster than every 2 minutes if anything else uses the same account.
- **Data and commands:** feature names below come from PyViCare's `Vitodens200W.json` fixture, a newer wall-hung boiler, not a 2008 controller (<https://github.com/openviess/PyViCare/tree/master/tests/response>): `heating.boiler.sensors.temperature.commonSupply`, `heating.dhw.sensors.temperature.hotWaterStorage`, `heating.sensors.temperature.outside`, `heating.burners.0`, `heating.burners.0.modulation`, `heating.burners.0.statistics`, `heating.circuits.0.operating.modes.active` (command `setMode` with `standby`, `heating`, `dhw`, `dhwAndHeating`), `heating.circuits.0.sensors.temperature.supply`, `heating.circuits.0.circulation.pump`, `heating.circuits.0.heating.curve` (`setCurve`), `heating.circuits.0.operating.programs.normal` (`setTemperature`), `heating.dhw.temperature.main` (`setTargetTemperature`). PyViCare warns that "not all properties … are available in the new API"; inference: an old controller behind a Vitoconnect exposes fewer.
- **Would a first call show what the Vitoconnect reports?** Yes. `GET https://api.viessmann-climatesolutions.com/iot/v1/equipment/installations?includeGateways=true` lists the gateway and the devices it sees, with a `modelId` (PyViCare's OPTO1 fixture shows a boiler `"VT 200 (HO1A / HO1B)"`, `modelId` `"VScotHO1_40"`). The features call then shows which datapoints exist. That would identify the controller remotely and show whether the Vitoconnect talks to it at all, at the cost of one owner sign-in. Optional; the type plate answers the same question for free.

## 4. Why the Vitoconnect may not work with the 2008 controller

What the sources say:

- The product page lists compatible controllers by type, including floor-standing "Vitotronic 200, Typ KO1B, KO2B, KW6, KW6A, KW6B, KW1, KW2, KW4, KW5 …", "Vitotronic 300, Typ KW3, GW2 …", "Vitotronic 100 Typ KC2B, KC4B, GC1 …" and wall-hung "Vitotronic 200, Typ HO1, HO1A, HO1B …", with the rule that controllers "inklusive Optolink-Schnittstelle" can be connected. It does not say which of OPTO1/OPTO2 fits which controller. No separate compatibility PDF was found.
- The optolink-splitter README doubts that a Vitoconnect works with KW-protocol controllers (untested).
- The Vitoconnect needs internet with ports 80/443/123/8883 open.

Possible explanations (all inference; to be checked on site):

1. The controller type is not on the list (e.g. a Vitotronic 100 KC2 without the "B", or a Vitotronic 200 KW2 with an old software index), or the boiler has no Optolink port and something else is plugged in.
2. KW-only controller: listed as compatible, but the cloud may expose only a few datapoints for it, which would look like "doesn't quite work" in the ViCare app.
3. The Optolink head is not seated well on the port (magnetic mount, dirty window, stray light).
4. Weak Wi-Fi at the boiler, or the router blocking port 8883 or 123.
5. The "old controller interfering" may be a second device: a separate heating-circuit controller (Vitotronic 200-H), a Vitotrol remote, or an old Vitocom on the same bus. Only the owner can say what is installed.

### On-site checklist for the owner

1. **Type plate of the controller** (the control unit on the boiler, usually behind the front cover): the full name, e.g. "Vitotronic 200, Typ KW2", and any "software index" or date code. A photo is best.
2. **Type plate of the boiler** (e.g. Vitola, Vitorond, Vitodens) and its year.
3. **Photo of the Optolink port** on the controller's front panel (the small infrared window), with the Vitoconnect head attached and removed.
4. **Vitoconnect label:** OPTO1 or OPTO2 (on the device or its box), and whether it came with a USB cable.
5. **Vitoconnect LEDs:** a short video or photo of their colours and blinking. Source: the product page says the two upper LEDs glow green after a successful setup; the full LED table is in the installation manual and was not found.
6. **What exactly fails:** no connection in the ViCare app, missing values, values frozen, drops out regularly?
7. **Other Viessmann parts:** remote controls on the wall, a second controller box, modules near the boiler.
8. **At the boiler:** a free power socket for a USB power supply, and Wi-Fi signal strength (a phone shows it).

## 5. Recommendation and shopping list

**Route:** ESP32 + DIY Optolink head + ESPHome (`vitohome`) + `web_server`, read by the app over HTTP. Vitoconnect unplugged.

Prices are our estimates, not from a shop page, except where noted. No ready-made ESP32 Optolink adapter with a price was found.

| Item | Qty | Approx. € | Note |
|---|---|---|---|
| ESP32 dev board (e.g. ESP32-DevKitC / "esp32dev") | 1 | 8–15 | The board `vitohome` and `optov` examples use |
| IR LED SFH 487-2 | 1 | 1 | From the VitoWiFi schematic; openv warns that other parts did not work |
| Phototransistor SFH 309 FA | 1 | 1 | Same |
| Resistors 180 Ω and 10 kΩ, small perfboard, wires | – | 3 | Per the VitoWiFi schematic |
| Holder for the head on the Optolink port (3D print or a magnet) | 1 | 0–5 | The port's mount is magnetic (inference from the original head) |
| USB power supply 5 V, ≥ 1 A, plus cable | 1 | 8 | Needs a socket at the boiler |
| Small case | 1 | 0–5 | Optional |
| **Total** | | **≈ 25–40** | Soldering required |

For comparison: the original Viessmann USB Optolink cable (part 7856059) is "ca. 100 €" (openv wiki, 2010) and is not usable with an ESP32.

**What the owner must supply before we go further:**

1. The controller's type plate (checklist item 1). It decides KW versus P300 and the datapoint addresses.
2. OPTO1 or OPTO2, and whether giving up the ViCare app is acceptable.
3. Who builds the head (soldering) and flashes ESPHome.
4. After flashing: the bridge's hostname or IP address, entered in the app's config (never in the repo).

## 6. The adapter in this branch

- `src/lib/integrations/adapters/viessmann/` (`types.ts`, `client.ts`, `adapter.ts`, `index.ts`), tests in `tests/unit/integrations/viessmann/`. Not registered; the main session wires it in.
- Config: `host` (same LAN guard as the other adapters), `pollIntervalMs` (default 30 s, minimum 5 s).
- Each poll does ten sequential `GET`s (an ESP serves few connections at once). No per-request retry, so a dead bridge fails one poll after one timeout instead of ten; the shared poller tolerates single failures. A poll that starts while the previous one is still running shares its result instead of starting a second set of requests.
- `connect` does a first full poll as the probe. It fails if the bridge is unreachable or exposes none of the expected entities.
- State has every field nullable plus `unavailableFields`, and `hardwareVerified: false`. No commands (`canSendCommands: false`).
- Fixtures follow the response shapes in ESPHome's REST docs (`sensor`, `binary_sensor`); the `text_sensor` shape is taken from ESPHome's `web_server.cpp` (`text_sensor_json_` sets `id`, `value`, `state`), not from the docs. Values are invented.

## 7. Open questions and what remains unproven

- **Nothing was tested on hardware.** No bridge exists yet; the adapter has only run against mocked responses.
- **`vitohome` entities through `web_server`:** inferred, not stated in its README. It defines standard ESPHome platforms (sensor, binary_sensor, text_sensor, …), which `web_server` serves, so this is likely, but the first flash must confirm it with a browser on `http://<bridge>/sensor/boiler_temperature`.
- **404 for missing `binary_sensor` / `text_sensor`:** read in ESPHome's source only for `sensor`. If another domain answered differently, a missing entity would fail the poll instead of becoming `null`.
- **Controller type and protocol.** Everything hinges on the type plate. A KW-only controller (KW1/KW2/KW3) is the likely case and is **unproven for `vitohome`**, whose KW confirmation is on a VScotHO1, a controller that also speaks P300. `optov` reports KW working on a Vitotronic 200 KW2, which suggests the protocol works with VitoWiFi-style code, but that is a different project.
- **Datapoint addresses** for the controller (modulation and the burner counters especially). Single-stage oil burners have no modulation.
- **DIY head reliability** on this port; the openv wiki stresses the exact IR parts.
- **ESPHome REST details:** whether names with spaces need URL encoding is not documented (the visible server code does not decode), hence the snake_case rule. `web_server` auth defaults to `basic` today and changes to `digest` in ESPHome 2027.1.0; the adapter has no auth yet. Decide whether to leave auth off on the LAN or add Basic auth to the adapter.
- **Operating-mode text:** the mapping from the controller's mode code to text lives in the YAML; codes differ between KW and P300.
- **Writes (later):** all routes can write; `vitohome` warns about EEPROM wear. Any future control follows the plan's hard rule 2 (explicit user action, confirmation, read-back) and should prefer ESPHome `number`/`select` entities (`POST /number/<name>/set?value=…`, documented).
- **Vitoconnect LED meanings** and a Vitoconnect compatibility PDF: not found.
- **Viessmann staff statement on local access:** not read (403); the "no local API" conclusion rests on the product page and PyViCare.
- **The plan's Viessmann row** in `docs/home-energy-plan.md` ("access would be the Viessmann cloud API") is superseded by this spike; that file was not edited here.

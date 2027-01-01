# Backup to Google Drive

A Google Apps Script that keeps the energy and air history in a "Feynman backup" folder in your Drive.

- **Air:** every night it loads the new 15-minute values of every Awair in your account from Awair's cloud. The first run also loads everything older that Awair still has.
- **Energy:** the inverter can't be reached from outside, so the iPhone app sends its finished days whenever it is open.

Missed runs are caught up. Except for oil, the script only adds and corrects values, and keeps what the sources have already dropped.

The oil entries can be changed and deleted in the app, so its list replaces `oil.csv`. The script refuses a list that is older, much shorter, or from a new install that lacks stored entries. If you want to start over with the app's list anyway, delete `oil.csv`.

| File                        | What                                                                                                       |
| --------------------------- | ---------------------------------------------------------------------------------------------------------- |
| `air-<monitor>-YYYY-MM.csv` | One Awair's 15-minute means: score, CO₂, temperature, humidity, VOC, PM2.5                                 |
| `energy-YYYY-MM.csv`        | The inverter's five-minute log, in watts                                                                   |
| `energy-days.csv`           | Totals per day in watt-hours, also from before the five-minute log                                         |
| `rod-YYYY-MM.csv`           | The heating rod's watt-hours per 15 minutes, and the water temperature                                     |
| `boiler-YYYY.csv`           | The burner's hours and starts as running totals, and the boiler's temperature, whenever the app sent them  |
| `weather-YYYY-MM.csv`       | The blinds' weather station per 15 minutes: strongest wind in m/s, light in kilolux, temperature, rain (1) |
| `data-use-YYYY-MM.csv`      | The router's data counters in bytes, in total and by device, whenever the app read them                    |
| `oil.csv`                   | The heating oil entries of the app: meter readings, deliveries and tank levels, in litres                  |
| `oil-YYYY-MM.csv`           | The same list as it was at the end of that month                                                           |

In `energy-days.csv`, the days up to 2025-05-15 come from Kostal's portal. It has no solar production, so `solar_wh` is direct use plus feed-in plus battery charge there, about 2.6 % less than the inverter's log would give. `bought_wh` and `battery_out_wh` are empty for those days.

In `weather-*.csv`, values from before the app had the weather station are hourly, so four rows in a row are the same.

In `data-use-*.csv`, the counters start again from zero when the router restarts. `device` is a code that stays the same for a device and isn't its hardware address.

Times are in UTC. You can rename or move the folder and the files, but don't edit or convert them: the script then stops with an error.

## Setup

Takes about ten minutes, on a computer, signed in to the Google account that should hold the backup.

1. Open <https://script.google.com/create> and name the project "Feynman backup".
2. Replace everything in `Code.gs` with [Code.js](Code.js).
3. Under Project Settings (the gear), turn on "Show "appsscript.json" manifest file in editor". Back in the editor, replace the contents of `appsscript.json` with [this one](appsscript.json).
4. Under Project Settings > Script Properties, add `AWAIR_TOKEN` with your Awair token as its value.
5. In the editor, open `Code.gs`, choose `setup` next to Run, and press Run. Google asks for permission and warns that it hasn't verified the app, because it is your own script: choose Advanced, then "Go to Feynman backup". It may only see Drive files that it created itself.
6. The log ends with "Done" and the key for the app. The Drive folder now has the first air files.
7. Choose Deploy > New deployment > Web app, execute as "Me", access "Anyone", and press Deploy. Copy the address that ends in `/exec`.
8. Enter the address and the key in the iPhone app's settings.

"Anyone" is needed because the app doesn't sign in to Google. Without the key the script stores nothing, and it never returns stored values. The key and the token stay in the script properties; don't put them in this repository.

## When something is wrong

Google emails you when a nightly run fails: the token stopped working, an Awair had no new values for two weeks (repeated for a week), or the app sent nothing for 30 days. If you delete the folder, the next run creates a new one with the air values that Awair still has.

After changing the code, save it; the nightly run uses it right away. If `doPost` or something it needs changed, also use Deploy > Manage deployments > Edit > New version, so that the address stays the same.

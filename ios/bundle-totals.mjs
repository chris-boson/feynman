// Packs the daily totals from Kostal's portal into the app, for the years before the inverter's own log.
// Usage: node ios/bundle-totals.mjs <file.csv>. Git ignores the result.
import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const [header, ...lines] = readFileSync(process.argv[2], 'utf8').replace(/^\uFEFF/, '').trim().split(/\r?\n/)
const names = header.split(',')
const days = {}
for (const line of lines) {
  const row = Object.fromEntries(line.split(',').map((value, index) => [names[index], value]))
  const wh = (name) => {
    const value = Number(row[name])
    if (!row[name] || !Number.isFinite(value)) throw new Error(`${name} is missing on ${row.date}`)
    return value
  }
  const houseFromSolar = wh('pv_consumption_wh'), fedIn = wh('feed_in_wh'), batteryIn = wh('battery_charge_wh')
  const houseFromBattery = wh('battery_consumption_wh'), houseFromGrid = wh('grid_consumption_wh')
  days[row.date] = {
    // The portal has no production. This sum lacks the inverter's losses, 2.6 % in the days that both sources know.
    solar: houseFromSolar + fedIn + batteryIn,
    houseFromSolar, houseFromBattery, houseFromGrid, fedIn, batteryIn,
    // Unknown here beyond what the house used, so these two are the least it can have been.
    bought: houseFromGrid, batteryOut: houseFromBattery,
  }
}
writeFileSync(join(import.meta.dirname, 'App/energy-totals.json'), JSON.stringify(days))
console.log(`${Object.keys(days).length} days`)

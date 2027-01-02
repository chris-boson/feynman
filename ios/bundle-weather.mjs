// Packs the blinds' weather station into the app: how to ask the hub for it, and its hourly values so far. Git ignores the result.
// Usage: node ios/bundle-weather.mjs <folder with protocol-key.json, hub.json (the station's number), the *-hourly.csv files and, for the weather archive, place.json with latitude, longitude and elevation>
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const folder = process.argv[2]
const json = (name) => JSON.parse(readFileSync(join(folder, name), 'utf8'))
const column = (name) => new Map(readFileSync(join(folder, `${name}-hourly.csv`), 'utf8').trim().split(/\r?\n/).slice(1).map((line) => {
  const [time, value] = line.split(',')
  return [Date.parse(time) / 1000, value === '' ? null : Number(value)]
}))
const columns = Object.fromEntries(['wind', 'light', 'temperature', 'rain'].map((name) => [name, column(name)]))
const times = [...new Set(Object.values(columns).flatMap((values) => [...values.keys()]))].sort((a, b) => a - b)
const hours = Object.fromEntries(Object.entries(columns).map(([name, values]) => [name, times.map((time) => values.get(time) ?? null)]))
const eui = existsSync(join(folder, 'hub.json')) ? json('hub.json').eui : null
const place = existsSync(join(folder, 'place.json')) ? json('place.json') : null
writeFileSync(join(import.meta.dirname, 'App/weather.json'), JSON.stringify({ key: json('protocol-key.json'), eui, place, hours: { times, ...hours } }))
console.log(`${times.length} hours, ${eui === null ? 'without' : 'with'} the station's number, ${place === null ? 'without' : 'with'} the archive's place`)

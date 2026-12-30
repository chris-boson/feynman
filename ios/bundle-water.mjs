// Packs my-PV's water temperatures and rod energy into the app. my-PV has no interface for this rod's history. Git ignores the result.
// Usage: node ios/bundle-water.mjs <file.csv with time_utc,water_c,rod_w for every quarter hour>
import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const [names, ...rows] = readFileSync(process.argv[2], 'utf8').trim().split(/\r?\n/).map((line) => line.split(','))
const column = (name) => names.indexOf(name)
const number = (text) => (text === '' || !Number.isFinite(Number(text)) ? null : Number(text))
const samples = new Map()
for (const row of rows) {
  const slot = Date.parse(row[column('time_utc')]) / 900_000
  if (!Number.isInteger(slot)) throw new Error(`${row[0]} isn't a quarter hour`)
  const watts = number(row[column('rod_w')])
  samples.set(slot, [number(row[column('water_c')]), watts === null ? null : Math.round(watts * 2.5) / 10])
}
// Math.min(...) can't take that many.
const order = [...samples.keys()].sort((a, b) => a - b), first = order[0], last = order.at(-1)
const slots = Array.from({ length: last - first + 1 }, (_, index) => samples.get(first + index) ?? [null, null])
writeFileSync(join(import.meta.dirname, 'App/water.json'), JSON.stringify({ first, water: slots.map(([water]) => water), wattHours: slots.map(([, energy]) => energy) }))
console.log(`${samples.size} quarter hours`)

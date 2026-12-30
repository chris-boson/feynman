// Packs heating oil readings into the app, for its first start. Git ignores the result.
// Usage: node ios/bundle-oil.mjs <file.csv with sheet_row,date,meter_l,note> [<date>=<litres in the tank that day>]
import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const [file, level] = process.argv.slice(2)
const rows = [[]]
// A quoted field may contain commas, line breaks and doubled quotes.
for (const [, quoted, plain, end] of readFileSync(file, 'utf8').replace(/^\uFEFF/, '').matchAll(/(?:"((?:[^"]|"")*)"|([^,\r\n]*))(,|\r?\n|$)/g)) {
  rows.at(-1).push(quoted?.replaceAll('""', '"') ?? plain)
  if (end !== ',') rows.push([])
}
const names = rows.shift()
const entries = []
for (const row of rows.filter((fields) => fields.some(Boolean))) {
  const { sheet_row, date, meter_l, note } = Object.fromEntries(names.map((name, index) => [name, row[index]]))
  const litres = Number(meter_l)
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !meter_l || !Number.isFinite(litres)) throw new Error(`Row ${sheet_row} isn't a reading`)
  entries.push({ id: `sheet-${sheet_row}`, day: date, kind: 'reading', litres, note: note ?? '' })
}
if (level) {
  const [day, litres] = level.split('=')
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || !(Number(litres) > 0)) throw new Error('The level must look like 2026-01-31=2000')
  entries.push({ id: 'first-level', day, kind: 'level', litres: Number(litres), note: '' })
}
writeFileSync(join(import.meta.dirname, 'App/oil.json'), JSON.stringify({ revision: 1, entries }))
console.log(`${entries.length} entries`)

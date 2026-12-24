// Packs the web version's day cache into the app, so that a new install doesn't download it all again.
// Usage: node ios/bundle-history.mjs <path to .data/energy-days-v1>. Git ignores the result.
import { readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const source = process.argv[2]
const days = {}
for (const name of readdirSync(source).sort()) {
  const day = /^(\d{4}-\d{2}-\d{2})\.json$/.exec(name)?.[1]
  if (day) days[day] = JSON.parse(readFileSync(join(source, name), 'utf8')).rows
}
writeFileSync(join(import.meta.dirname, 'App/energy-history.json'), JSON.stringify(days))
console.log(`${Object.keys(days).length} days`)

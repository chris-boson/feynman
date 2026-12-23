import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'fs'
import { join } from 'path'
import { berlinDate, shiftDate } from './dates'
import type { DayTotals, TimedLogRow } from './days'

// Bump when the stored shape changes; older directories are simply ignored.
const VERSION_DIR = 'energy-days-v1'
const DATE_FILE = /^(\d{4}-\d{2}-\d{2})\.json$/

export interface StoredDay {
  totals: DayTotals
  rows: TimedLogRow[]
}

export interface BackfillState {
  earliest?: string
}

export interface DayStore {
  has(date: string): boolean
  read(date: string): StoredDay | null
  write(date: string, rows: TimedLogRow[], totals: DayTotals): void
  dates(): string[]
  totalsBetween(from: string, to: string): DayTotals[]
  readState(): BackfillState
  writeState(state: BackfillState): void
}

// Compact rows: about 15 kB per day instead of 60.
type PackedRow = [number, ...(number | null)[]]
const FIELDS = ['pvW', 'batteryW', 'socPercent', 'homeFromBatteryW', 'homeFromPvW', 'homeFromGridW', 'acW', 'houseW', 'seconds'] as const

const pack = (r: TimedLogRow): PackedRow => [r.t.getTime(), ...FIELDS.map((f) => r[f])]
const unpack = (p: PackedRow): TimedLogRow =>
  Object.fromEntries([['t', new Date(p[0])], ...FIELDS.map((f, i) => [f, p[i + 1]])]) as unknown as TimedLogRow

export function dataDir(): string {
  return process.env.FEYNMAN_DATA_DIR || './.data'
}

export function createDayStore(root: string = dataDir()): DayStore {
  const dir = join(root, VERSION_DIR)
  // Turbopack warns (TP1004) on fs paths without a constant part, hence the literal `.json` suffixes.
  const file = (name: string) => join(dir, `${name}.json`)
  let index: Set<string> | null = null
  const known = () => {
    if (!index) {
      index = new Set(
        existsSync(dir)
          ? readdirSync(dir)
              .map((f) => DATE_FILE.exec(f)?.[1])
              .filter((d): d is string => Boolean(d))
          : []
      )
    }
    return index
  }

  // Period views read hundreds of days; their totals stay in memory after the first read.
  const totalsCache = new Map<string, DayTotals>()

  const read = (date: string): StoredDay | null => {
    if (!known().has(date)) return null
    const raw = JSON.parse(readFileSync(file(date), 'utf8')) as { totals: DayTotals; rows: PackedRow[] }
    totalsCache.set(date, raw.totals)
    return { totals: raw.totals, rows: raw.rows.map(unpack) }
  }
  const totalsOf = (date: string) => totalsCache.get(date) ?? read(date)!.totals

  return {
    has: (date) => known().has(date),
    read,
    write(date, rows, totals) {
      mkdirSync(dir, { recursive: true })
      writeFileSync(file(date), JSON.stringify({ totals, rows: rows.map(pack) }), 'utf8')
      known().add(date)
      totalsCache.set(date, totals)
    },
    dates: () => Array.from(known()).sort(),
    totalsBetween(from, to) {
      return Array.from(known())
        .filter((d) => d >= from && d <= to)
        .sort()
        .map(totalsOf)
    },
    readState() {
      return existsSync(file('state')) ? (JSON.parse(readFileSync(file('state'), 'utf8')) as BackfillState) : {}
    },
    writeState(state) {
      mkdirSync(dir, { recursive: true })
      writeFileSync(file('state'), JSON.stringify(state), 'utf8')
    },
  }
}

// A day's last row is logged at about 00:00 of the next day; wait a little past midnight for it.
const SETTLE_MS = 15 * 60 * 1000

export function isCacheable(date: string, now: Date = new Date()): boolean {
  const today = berlinDate(now)
  if (date >= today) return false
  if (date < shiftDate(today, -1)) return true
  return berlinDate(new Date(now.getTime() - SETTLE_MS)) === today
}

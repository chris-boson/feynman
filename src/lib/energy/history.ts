import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'fs'
import { join } from 'path'
import { isValidDate } from './dates'

export { berlinDate, isValidDate } from './dates'

export interface TimedRow {
  t: Date
}

export interface DayHistory<T extends TimedRow> {
  date: string
  rows: T[]
  cached: boolean
}

interface Deps<T extends TimedRow> {
  fetchDay: (date: string) => Promise<T[]>
  cacheDir: string
  today: string
}

export function historyCacheDir(): string {
  return process.env.ENERGY_HISTORY_CACHE_DIR || './.data/history'
}

export async function getDayHistory<T extends TimedRow>(date: string, deps: Deps<T>): Promise<DayHistory<T>> {
  if (!isValidDate(date)) throw new Error(`Invalid date: ${date}`)
  if (date > deps.today) throw new Error(`Date is in the future: ${date}`)

  const file = join(deps.cacheDir, `${date}.json`)
  const finished = date < deps.today

  if (finished && existsSync(file)) {
    const parsed = JSON.parse(readFileSync(file, 'utf8')) as { rows: (Omit<T, 't'> & { t: string })[] }
    return { date, rows: parsed.rows.map((r) => ({ ...r, t: new Date(r.t) }) as unknown as T), cached: true }
  }

  const rows = await deps.fetchDay(date)
  if (finished && rows.length > 0) {
    mkdirSync(deps.cacheDir, { recursive: true })
    writeFileSync(file, JSON.stringify({ rows }), 'utf8')
  }
  return { date, rows, cached: false }
}

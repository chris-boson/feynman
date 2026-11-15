import type { LogRow } from '../integrations/adapters/kostal/logdata'
import type { OwnerSettings } from '../settings'
import { berlinDate, shiftDate } from './dates'
import { isCacheable, type DayStore } from './day-store'
import {
  assignSeconds,
  dayTotals,
  groupByBerlinDay,
  type DayTotals,
  type TimedLogRow,
} from './days'
import type { LogQueue } from './log-queue'

export class NotConnectedError extends Error {
  constructor() {
    super('Inverter is not connected')
  }
}

export interface DayHistory {
  date: string
  rows: TimedLogRow[]
  totals: DayTotals
  cached: boolean
}

interface Deps {
  store: DayStore
  queue: LogQueue
  /** Null while the inverter is not connected. */
  fetchLogRange: ((begin: string, end: string) => Promise<LogRow[]>) | null
  settings: OwnerSettings
  now: () => Date
  /** Shared across requests: today's log takes a full download, so a reload within FRESH_MS reuses it. */
  recent?: Map<string, { at: number; value: Promise<DayHistory> }>
}

const FRESH_MS = 120_000

export function createHistoryService({
  store,
  queue,
  fetchLogRange,
  settings,
  now,
  recent = new Map(),
}: Deps) {
  return {
    async getDay(date: string): Promise<DayHistory> {
      const stored = store.read(date)
      if (stored) return { date, ...stored, cached: true }
      const hit = recent.get(date)
      if (hit && now().getTime() - hit.at < FRESH_MS) return hit.value
      if (!fetchLogRange) throw new NotConnectedError()
      const value = fetchDay(fetchLogRange, date)
      for (const [key, entry] of Array.from(recent.entries()))
        if (now().getTime() - entry.at >= FRESH_MS) recent.delete(key)
      recent.set(date, { at: now().getTime(), value })
      value.catch(() => {
        if (recent.get(date)?.value === value) recent.delete(date)
      })
      return value
    },
  }

  async function fetchDay(
    fetchLogRange: (b: string, e: string) => Promise<LogRow[]>,
    date: string
  ): Promise<DayHistory> {
    const today = berlinDate(now())
    // The day's last row is logged just after the next midnight.
    const end = date < today ? shiftDate(date, 1) : date
    const rows = assignSeconds(
      await queue.run(() => fetchLogRange(date, end), 'interactive')
    )
    const dayRows = groupByBerlinDay(rows).get(date) ?? []
    const totals = dayTotals(date, dayRows, settings)
    if (isCacheable(date, now())) store.write(date, dayRows, totals)
    return { date, rows: dayRows, totals, cached: false }
  }
}

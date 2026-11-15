import type { LogRow } from '../integrations/adapters/kostal/logdata'
import type { OwnerSettings } from '../settings'
import { berlinDate, shiftDate } from './dates'
import { isCacheable, type DayStore } from './day-store'
import { assignSeconds, dayTotals, groupByBerlinDay } from './days'

export interface BackfillDeps {
  store: DayStore
  /** One log download; callers route it through the shared log queue. */
  fetchRange: (begin: string, end: string) => Promise<LogRow[]>
  isReady: () => boolean
  now: () => Date
  settings: OwnerSettings
  /** A 76-day request worked and an 8-month one timed out. A week takes ~20 s, which is how long a Day view may wait behind it. */
  chunkDays?: number
  /** How far back the probe looks for the start of the log. */
  probeYears?: number
}

export type StepResult = 'probed' | 'progress' | 'done' | 'waiting' | 'failed'

export interface BackfillStatus {
  earliest: string | null
  missingDays: number
  lastError: string | null
  active: boolean
}

export interface Backfill {
  /** Does one unit of work: one probe search, or one chunk download. */
  step(): Promise<StepResult>
  status(): BackfillStatus
  /** Loops `step` with pauses until stopped. Never throws. */
  start(opts?: { pauseMs?: number; idleMs?: number; retryMs?: number }): void
  stop(): void
}

export function createBackfill({
  store,
  fetchRange,
  isReady,
  now,
  settings,
  chunkDays = 7,
  probeYears = 10,
}: BackfillDeps): Backfill {
  let lastError: string | null = null
  let active = false
  let timer: ReturnType<typeof setTimeout> | null = null
  let running = false

  const lastFinishedDay = () => {
    const today = berlinDate(now())
    const yesterday = shiftDate(today, -1)
    return isCacheable(yesterday, now()) ? yesterday : shiftDate(today, -2)
  }

  const missing = (earliest: string): string[] => {
    const days: string[] = []
    for (let d = lastFinishedDay(); d >= earliest; d = shiftDate(d, -1)) if (!store.has(d)) days.push(d)
    return days
  }

  const hasRows = async (day: string) => (await fetchRange(day, day)).length > 0

  // Binary search over single days: everything before the log's start comes back header-only.
  async function probe(): Promise<string | null> {
    const newest = lastFinishedDay()
    if (!(await hasRows(newest))) return null
    let lo = shiftDate(newest, -Math.round(probeYears * 365))
    if (await hasRows(lo)) return lo
    let hi = newest
    while (daysBetween(lo, hi) > 1) {
      const mid = shiftDate(lo, Math.floor(daysBetween(lo, hi) / 2))
      if (await hasRows(mid)) hi = mid
      else lo = mid
    }
    return hi
  }

  async function fillChunk(newestMissing: string, earliest: string) {
    let oldest = newestMissing
    while (
      daysBetween(oldest, newestMissing) + 1 < chunkDays &&
      shiftDate(oldest, -1) >= earliest &&
      !store.has(shiftDate(oldest, -1))
    ) {
      oldest = shiftDate(oldest, -1)
    }
    // One extra day: the last row of a day is logged just after the next midnight.
    const rows = assignSeconds(await fetchRange(oldest, shiftDate(newestMissing, 1)))
    const byDay = groupByBerlinDay(rows)
    for (let d = oldest; d <= newestMissing; d = shiftDate(d, 1)) {
      const dayRows = byDay.get(d) ?? []
      store.write(d, dayRows, dayTotals(d, dayRows, settings))
    }
  }

  async function step(): Promise<StepResult> {
    if (!isReady()) return 'waiting'
    active = true
    try {
      let { earliest } = store.readState()
      if (!earliest) {
        const found = await probe()
        if (!found) {
          lastError = null
          return 'done'
        }
        store.writeState({ earliest: found })
        lastError = null
        return 'probed'
      }
      const todo = missing(earliest)
      if (todo.length === 0) {
        lastError = null
        return 'done'
      }
      await fillChunk(todo[0], earliest)
      lastError = null
      earliest = store.readState().earliest
      return missing(earliest as string).length === 0 ? 'done' : 'progress'
    } catch (err) {
      lastError = err instanceof Error ? err.message : String(err)
      return 'failed'
    } finally {
      active = false
    }
  }

  return {
    step,
    status() {
      const earliest = store.readState().earliest ?? null
      return { earliest, missingDays: earliest ? missing(earliest).length : 0, lastError, active }
    },
    start({ pauseMs = 3000, idleMs = 30 * 60 * 1000, retryMs = 5 * 60 * 1000 } = {}) {
      if (running) return
      running = true
      const loop = async () => {
        const result = await step()
        if (!running) return
        const delay = result === 'done' ? idleMs : result === 'waiting' ? 30000 : result === 'failed' ? retryMs : pauseMs
        timer = setTimeout(() => void loop(), delay)
      }
      void loop()
    },
    stop() {
      running = false
      if (timer) clearTimeout(timer)
      timer = null
    },
  }
}

function daysBetween(a: string, b: string): number {
  return Math.round((Date.parse(`${b}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86400000)
}

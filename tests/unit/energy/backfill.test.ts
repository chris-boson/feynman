import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { mkdtempSync, rmSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import type { LogRow } from '@/lib/integrations/adapters/kostal/logdata'
import { createBackfill } from '@/lib/energy/backfill'
import { createDayStore } from '@/lib/energy/day-store'
import { shiftDate } from '@/lib/energy/dates'
import { defaultSettings } from '@/lib/settings'

const EARLIEST = '2026-09-03'
const TODAY = '2026-11-15'
const NOW = new Date('2026-11-15T14:00:00+01:00')

// A fake inverter log: one row per hour from EARLIEST on, empty before; mimics the 00:00 row of the next day.
function fakeLog(begin: string, end: string): LogRow[] {
  const rows: LogRow[] = []
  for (let d = begin; d <= end; d = shiftDate(d, 1)) {
    if (d < EARLIEST || d > TODAY) continue
    for (let h = 0; h < 24; h++) {
      const t = new Date(`${d}T${String(h).padStart(2, '0')}:00:07+01:00`)
      rows.push({ t, pvW: 100, batteryW: 0, socPercent: 50, homeFromBatteryW: 0, homeFromPvW: 100, homeFromGridW: 200, acW: 100, houseW: 300 })
    }
  }
  return rows
}

describe('createBackfill', () => {
  let dir: string
  let calls: [string, string][]
  let fetchRange: (b: string, e: string) => Promise<LogRow[]>

  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), 'backfill-'))
    calls = []
    fetchRange = vi.fn(async (b: string, e: string) => {
      calls.push([b, e])
      return fakeLog(b, e)
    })
  })
  afterEach(() => rmSync(dir, { recursive: true, force: true }))

  const make = (over: Partial<Parameters<typeof createBackfill>[0]> = {}) =>
    createBackfill({
      store: createDayStore(dir),
      fetchRange,
      isReady: () => true,
      now: () => NOW,
      settings: defaultSettings(),
      ...over,
    })

  const runAll = async (bf: ReturnType<typeof make>) => {
    for (let i = 0; i < 200; i++) if ((await bf.step()) === 'done') return
    throw new Error('backfill did not finish')
  }

  it('finds the earliest logged day by probing single days, and remembers it', async () => {
    const bf = make()
    await bf.step()
    expect(createDayStore(dir).readState().earliest).toBe(EARLIEST)
    expect(calls.every(([b, e]) => b === e)).toBe(true)
    expect(calls.length).toBeLessThan(16)
  })

  it('fills every finished day from the newest backwards, in ranges of at most two weeks plus the next day', async () => {
    const bf = make()
    await runAll(bf)
    const store = createDayStore(dir)
    expect(store.dates()[0]).toBe(EARLIEST)
    expect(store.dates().at(-1)).toBe('2026-11-14')
    expect(store.has(TODAY)).toBe(false)

    const ranges = calls.filter(([b, e]) => b !== e)
    expect(ranges[0][1]).toBe(TODAY) // newest chunk first, ending with the day after its last day
    for (const [b, e] of ranges) {
      const days = (Date.parse(e) - Date.parse(b)) / 86400000 + 1
      expect(days).toBeLessThanOrEqual(15)
    }
    // Every finished day gets its full 24 rows, including the one logged at 00:00 the next day.
    expect(store.read('2026-10-01')!.totals.rows).toBe(24)
  })

  it('does not refetch finished days after a restart', async () => {
    await runAll(make())
    calls.length = 0
    await runAll(make())
    expect(calls).toEqual([])
  })

  it('resumes where it stopped', async () => {
    const bf = make()
    await bf.step() // probe
    await bf.step() // first chunk
    const done = createDayStore(dir).dates().length
    calls.length = 0
    await runAll(make())
    expect(calls.length).toBeGreaterThan(0)
    expect(calls.some(([, e]) => e === TODAY)).toBe(false)
    expect(createDayStore(dir).dates().length).toBeGreaterThan(done)
  })

  it('waits while the inverter is not connected', async () => {
    expect(await make({ isReady: () => false }).step()).toBe('waiting')
    expect(calls).toEqual([])
  })

  it('reports a failed download without throwing and tries again later', async () => {
    let fail = true
    const flaky = vi.fn(async (b: string, e: string) => {
      if (fail) throw new Error('HTTP 504')
      return fakeLog(b, e)
    })
    const bf = make({ fetchRange: flaky })
    expect(await bf.step()).toBe('failed')
    expect(bf.status().lastError).toMatch(/504/)
    fail = false
    await runAll(bf)
    expect(bf.status().lastError).toBeNull()
  })

  it('reports how far back the data goes and how much is left', async () => {
    const bf = make()
    await bf.step()
    await bf.step()
    const s = bf.status()
    expect(s.earliest).toBe(EARLIEST)
    expect(s.missingDays).toBeGreaterThan(0)
    await runAll(bf)
    expect(bf.status().missingDays).toBe(0)
  })
})

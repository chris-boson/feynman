import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { mkdtempSync, readdirSync, rmSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { createDayStore, isCacheable } from '@/lib/energy/day-store'
import { assignSeconds, dayTotals } from '@/lib/energy/days'
import { defaultSettings } from '@/lib/settings'

const settings = defaultSettings()

describe('createDayStore', () => {
  let dir: string
  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), 'day-store-'))
  })
  afterEach(() => rmSync(dir, { recursive: true, force: true }))

  const rows = assignSeconds([
    { t: new Date('2026-11-14T11:00:00Z'), pvW: 100, batteryW: 0, socPercent: 5, homeFromBatteryW: 0, homeFromPvW: 100, homeFromGridW: 300, acW: 100, houseW: 400 },
  ])

  it('round-trips a day with its rows and totals', () => {
    const store = createDayStore(dir)
    const totals = dayTotals('2026-11-14', rows, settings)
    store.write('2026-11-14', rows, totals)
    const again = createDayStore(dir).read('2026-11-14')!
    expect(again.totals).toEqual(totals)
    expect(again.rows[0].t.toISOString()).toBe('2026-11-14T11:00:00.000Z')
    expect(again.rows[0].houseW).toBe(400)
    expect(again.rows[0].seconds).toBe(300)
  })

  it('remembers days with no log rows so a restart does not ask again', () => {
    const store = createDayStore(dir)
    store.write('2025-04-01', [], dayTotals('2025-04-01', [], settings))
    expect(createDayStore(dir).has('2025-04-01')).toBe(true)
  })

  it('lists cached days and keeps the probe state', () => {
    const store = createDayStore(dir)
    store.write('2026-11-13', rows, dayTotals('2026-11-13', rows, settings))
    store.write('2026-11-12', rows, dayTotals('2026-11-12', rows, settings))
    store.writeState({ earliest: '2025-05-01' })
    const again = createDayStore(dir)
    expect(again.dates()).toEqual(['2026-11-12', '2026-11-13'])
    expect(again.readState()).toEqual({ earliest: '2025-05-01' })
    expect(again.totalsBetween('2026-11-13', '2026-11-20').map((t) => t.date)).toEqual(['2026-11-13'])
  })

  it('keeps its files in a versioned directory, apart from older caches', () => {
    createDayStore(dir).write('2026-11-13', rows, dayTotals('2026-11-13', rows, settings))
    expect(readdirSync(dir)).toEqual(['energy-days-v1'])
  })
})

describe('isCacheable', () => {
  it('never caches today', () => {
    expect(isCacheable('2026-11-15', new Date('2026-11-15T20:00:00+01:00'))).toBe(false)
  })
  it('caches yesterday only once its last row (logged just after midnight) is in', () => {
    expect(isCacheable('2026-11-14', new Date('2026-11-15T00:05:00+01:00'))).toBe(false)
    expect(isCacheable('2026-11-14', new Date('2026-11-15T00:20:00+01:00'))).toBe(true)
  })
  it('caches older days', () => {
    expect(isCacheable('2026-11-01', new Date('2026-11-15T00:01:00+01:00'))).toBe(true)
  })
})

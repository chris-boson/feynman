import { describe, expect, it } from 'vitest'
import { dayDomain, dayTicks, periodRange, toBars } from '@/lib/energy/history-view'
import type { DayTotals } from '@/lib/energy/days'

describe('periodRange', () => {
  it('week and month end with the last finished day and step back by whole periods', () => {
    expect(periodRange('week', 0, '2026-11-14')).toMatchObject({ from: '2026-11-08', to: '2026-11-14' })
    expect(periodRange('week', 1, '2026-11-14')).toMatchObject({ from: '2026-11-01', to: '2026-11-07' })
    expect(periodRange('month', 0, '2026-11-14')).toMatchObject({ from: '2026-10-16', to: '2026-11-14' })
  })
  it('year covers twelve calendar months up to the last finished day', () => {
    expect(periodRange('year', 0, '2026-11-14')).toMatchObject({ from: '2025-12-01', to: '2026-11-14' })
    expect(periodRange('year', 1, '2026-11-14')).toMatchObject({ from: '2024-12-01', to: '2025-11-30' })
  })
  it('labels the range for people', () => {
    expect(periodRange('week', 0, '2026-11-14').label).toBe('8 – 14 Nov 2026')
    expect(periodRange('year', 0, '2026-11-14').label).toBe('Dec 2025 – Nov 2026')
  })
})

describe('dayDomain / dayTicks', () => {
  it('spans the Berlin day, including the 23-hour DST day', () => {
    const [a, b] = dayDomain('2026-11-14')
    expect(new Date(a).toISOString()).toBe('2026-11-13T23:00:00.000Z')
    expect((b - a) / 3600000).toBe(24)
    const [c, d] = dayDomain('2026-03-29')
    expect((d - c) / 3600000).toBe(23)
  })
  it('puts a tick every three hours on the local clock', () => {
    const ticks = dayTicks('2026-11-14')
    expect(ticks).toHaveLength(9)
    expect(new Date(ticks[2]).toISOString()).toBe('2026-11-14T05:00:00.000Z') // 06:00 local
  })
})

describe('toBars', () => {
  const day = (date: string): DayTotals => ({
    date,
    rows: 288,
    coverage: 1,
    solarWh: 5000,
    houseWh: 9000,
    houseFromPvWh: 3000,
    houseFromBatteryWh: 1000,
    houseFromGridWh: 5000,
    boughtWh: 5200,
    batteryInWh: 1100,
    batteryOutWh: 1000,
    carEstWh: 4000,
    exportCandidateWh: 700,
  })

  it('one bar per day in kWh, with gaps for days without data', () => {
    const bars = toBars('week', [day('2026-11-08'), day('2026-11-10')], periodRange('week', 0, '2026-11-14'))
    expect(bars).toHaveLength(7)
    expect(bars[0]).toMatchObject({ key: '2026-11-08', label: 'Sun 8', solar: 5, fromPv: 3, fromBattery: 1, fromGrid: 5, car: 4, fedIn: 0.7 })
    expect(bars[1]).toMatchObject({ key: '2026-11-09', solar: null })
  })

  it('one bar per month for the year view', () => {
    const bars = toBars('year', [day('2026-10-01'), day('2026-10-02'), day('2026-11-01')], periodRange('year', 0, '2026-11-14'))
    expect(bars).toHaveLength(12)
    expect(bars.at(-2)).toMatchObject({ key: '2026-10', label: 'Oct', solar: 10, fedIn: 1.4, days: 2 })
    expect(bars.at(-1)).toMatchObject({ key: '2026-11', solar: 5, days: 1 })
  })
})

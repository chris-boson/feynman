import { describe, expect, it } from 'vitest'
import { todayTotals } from '@/lib/energy/today'
import type { KostalEnergyStats } from '@/lib/integrations/adapters/kostal/types'

// Real day statistics, 2026-11-15 ~15:10.
const stats: KostalEnergyStats = {
  solarTodayWh: 5391,
  yieldTodayWh: 4729,
  homeConsumptionTodayWh: 40021,
  homeFromPvTodayWh: 4049,
  homeFromBatteryTodayWh: 660,
  homeFromGridTodayWh: 35312,
  gridFeedInTodayWh: 20,
  gridImportTodayWh: 35312,
  batteryChargeTodayWh: 1014,
  batteryFromGridTodayWh: 0,
  batteryDischargeTodayWh: 692,
  autarkyPercent: 12,
  ownConsumptionRatePercent: 99.6,
}

describe('todayTotals', () => {
  it('lists each total once, in reading order', () => {
    expect(todayTotals(stats).map((t) => [t.key, t.value])).toEqual([
      ['solar', 5391],
      ['house', 40021],
      ['bought', 35312],
      ['fedIn', 20],
      ['batteryIn', 1014],
      ['batteryOut', 692],
      ['selfSufficiency', 12],
    ])
  })

  it('marks the self-sufficiency as a percentage and the rest as energy', () => {
    const units = Object.fromEntries(todayTotals(stats).map((t) => [t.key, t.unit]))
    expect(units.selfSufficiency).toBe('%')
    expect(units.solar).toBe('Wh')
  })

  it('returns no rows without statistics', () => {
    expect(todayTotals(null)).toEqual([])
  })
})

import { describe, expect, it } from 'vitest'
import type { LogRow } from '@/lib/integrations/adapters/kostal/logdata'
import { assignSeconds, dayTotals, groupByBerlinDay, sumDays, byMonth, type DayTotals } from '@/lib/energy/days'
import { defaultSettings } from '@/lib/settings'

const settings = defaultSettings()
const local = (s: string) => new Date(`${s}+01:00`) // Berlin winter time

function row(t: Date, o: Partial<LogRow> = {}): LogRow {
  return {
    t,
    pvW: 0,
    batteryW: 0,
    socPercent: 50,
    homeFromBatteryW: 0,
    homeFromPvW: 0,
    homeFromGridW: 0,
    acW: 0,
    houseW: 0,
    ...o,
  }
}

describe('assignSeconds', () => {
  it('gives each row the time since the previous one, a nominal 5 minutes for the first and after gaps', () => {
    const rows = [
      row(local('2026-11-14T10:00:00')),
      row(local('2026-11-14T10:05:01')),
      row(local('2026-11-14T12:00:00')),
    ]
    expect(assignSeconds(rows).map((r) => r.seconds)).toEqual([300, 301, 300])
  })
})

describe('groupByBerlinDay', () => {
  it('puts the row logged just after midnight into the day it averages', () => {
    const rows = assignSeconds([
      row(local('2026-11-13T23:55:07')),
      row(local('2026-11-14T00:00:07')),
      row(local('2026-11-14T00:05:07')),
    ])
    const days = groupByBerlinDay(rows)
    expect(Array.from(days.keys())).toEqual(['2026-11-13', '2026-11-14'])
    expect(days.get('2026-11-13')).toHaveLength(2)
    expect(days.get('2026-11-14')).toHaveLength(1)
  })

  it('uses Berlin time across the DST change', () => {
    // 00:10 and 00:15 summer time on 30 March, still the 29th in UTC and in winter time.
    const rows = assignSeconds([row(new Date('2026-03-29T22:10:00Z')), row(new Date('2026-03-29T22:15:00Z'))])
    expect(Array.from(groupByBerlinDay(rows).keys())).toEqual(['2026-03-30'])
  })
})

describe('dayTotals', () => {
  const day = assignSeconds([
    row(local('2026-11-14T11:55:00')),
    // Sunny row: 3 kW PV, 1 kW into the battery, house 1.2 kW from PV, 0.8 kW exported.
    row(local('2026-11-14T12:00:00'), { pvW: 3000, batteryW: -1000, homeFromPvW: 1200, acW: 2000, houseW: 1200 }),
    // Evening row: battery gives 500 W, grid 300 W.
    row(local('2026-11-14T12:05:00'), { batteryW: 500, homeFromBatteryW: 480, homeFromGridW: 300, acW: 480, houseW: 780 }),
    // Grid charging the battery through the inverter.
    row(local('2026-11-14T12:10:00'), { batteryW: -1200, homeFromGridW: 200, acW: -1300, houseW: 200 }),
  ]).slice(1)

  const t = dayTotals('2026-11-14', day, settings)
  const wh = (w: number) => (w * 300) / 3600

  it('integrates solar and the house by source', () => {
    expect(t.solarWh).toBeCloseTo(wh(3000))
    expect(t.houseFromPvWh).toBeCloseTo(wh(1200))
    expect(t.houseFromBatteryWh).toBeCloseTo(wh(480))
    expect(t.houseFromGridWh).toBeCloseTo(wh(500))
    expect(t.houseWh).toBeCloseTo(wh(1200 + 480 + 500))
  })

  it('counts grid charging of the battery as bought', () => {
    expect(t.boughtWh).toBeCloseTo(wh(300 + 200 + 1300))
  })

  it('splits battery energy by direction', () => {
    expect(t.batteryInWh).toBeCloseTo(wh(1000 + 1200))
    expect(t.batteryOutWh).toBeCloseTo(wh(500))
  })

  it('keeps the export candidate separate (not validated against the stats)', () => {
    expect(t.exportCandidateWh).toBeCloseTo(wh(800))
  })

  it('reports how much of the day the log covers', () => {
    expect(t.rows).toBe(3)
    expect(t.coverage).toBeCloseTo(900 / 86400)
  })

  it('labels a night block as car (est.), never daytime loads', () => {
    const night = assignSeconds(
      ['01:00', '01:05', '01:10', '01:15'].map((hm) => row(local(`2026-11-14T${hm}:00`), { houseW: 8650, homeFromGridW: 8650 }))
    )
    expect(dayTotals('2026-11-14', night, settings).carEstWh).toBeCloseTo(((8650 - 250) * 1200) / 3600 + 0, 0)
    expect(t.carEstWh).toBe(0)
  })

  it('an empty day is all zeros with no coverage', () => {
    expect(dayTotals('2026-11-14', [], settings)).toMatchObject({ solarWh: 0, houseWh: 0, rows: 0, coverage: 0 })
  })
})

describe('sumDays / byMonth', () => {
  const d = (date: string, solarWh: number, houseWh: number): DayTotals => ({
    date,
    rows: 288,
    coverage: 1,
    solarWh,
    houseWh,
    houseFromPvWh: houseWh / 2,
    houseFromBatteryWh: 0,
    houseFromGridWh: houseWh / 2,
    boughtWh: houseWh / 2,
    batteryInWh: 0,
    batteryOutWh: 0,
    carEstWh: 0,
    exportCandidateWh: solarWh / 10,
  })

  it('sums a period and derives self-sufficiency from it', () => {
    const s = sumDays([d('2026-11-01', 1000, 4000), d('2026-11-02', 3000, 4000)])
    expect(s.solarWh).toBe(4000)
    expect(s.houseWh).toBe(8000)
    expect(s.selfSufficiencyPercent).toBeCloseTo(50)
    // Year to date the per-interval export matched the inverter's feed-in formula within 0.5 %.
    expect(s.fedInWh).toBeCloseTo(400)
    expect(s.days).toBe(2)
  })

  it('groups days into calendar months', () => {
    const months = byMonth([d('2026-10-31', 1, 2), d('2026-11-01', 3, 4), d('2026-11-02', 5, 6)])
    expect(months.map((m) => [m.month, m.solarWh, m.days])).toEqual([
      ['2026-10', 1, 1],
      ['2026-11', 8, 2],
    ])
  })
})

import { describe, it, expect } from 'vitest'
import { readFileSync } from 'fs'
import { join } from 'path'
import { parseLogData } from '@/lib/integrations/adapters/kostal/logdata'
import { toChartPoints, dailyTotals } from '@/lib/energy/history-chart'

const rows = parseLogData(
  readFileSync(join(__dirname, '../integrations/kostal/fixtures/logdata-sample.txt'), 'utf8')
)

describe('toChartPoints', () => {
  it('keeps one point per log row with epoch-ms time and clamps PV noise at zero', () => {
    const points = toChartPoints(rows)
    expect(points).toHaveLength(rows.length)
    expect(points[0].time).toBe(rows[0].t.getTime())
    expect(points.every((p) => p.solar === null || p.solar >= 0)).toBe(true)
  })

  it('maps the house supply split from the HC columns', () => {
    const p = toChartPoints(rows)[0]
    expect(p.fromPv).toBe(rows[0].homeFromPvW)
    expect(p.fromBattery).toBe(rows[0].homeFromBatteryW)
    expect(p.fromGrid).toBe(rows[0].homeFromGridW)
  })
})

describe('dailyTotals', () => {
  it('sums the house supply split into the house total', () => {
    const t = dailyTotals(rows)
    expect(t.houseWh).toBeCloseTo(t.fromPvWh + t.fromBatteryWh + t.fromGridWh, 6)
    expect(t.solarWh).toBeGreaterThan(0)
  })

  it('returns zeros for an empty day', () => {
    expect(dailyTotals([])).toEqual({ solarWh: 0, fromPvWh: 0, fromBatteryWh: 0, fromGridWh: 0, houseWh: 0 })
  })
})

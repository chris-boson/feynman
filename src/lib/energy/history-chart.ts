import { integrateWh, type LogRow } from '@/lib/integrations/adapters/kostal/logdata'

export interface ChartPoint {
  time: number
  fromGrid: number | null
  fromPv: number | null
  fromBattery: number | null
  solar: number | null
  soc: number | null
}

export interface DailyTotals {
  solarWh: number
  fromPvWh: number
  fromBatteryWh: number
  fromGridWh: number
  houseWh: number
}

const nonNegative = (w: number | null) => (w === null ? null : Math.max(0, w))

export function toChartPoints(rows: LogRow[]): ChartPoint[] {
  return rows.map((r) => ({
    time: r.t.getTime(),
    fromGrid: r.homeFromGridW,
    fromPv: r.homeFromPvW,
    fromBattery: r.homeFromBatteryW,
    solar: nonNegative(r.pvW),
    soc: r.socPercent,
  }))
}

export function dailyTotals(rows: LogRow[]): DailyTotals {
  const fromPvWh = integrateWh(rows, 'homeFromPvW')
  const fromBatteryWh = integrateWh(rows, 'homeFromBatteryW')
  const fromGridWh = integrateWh(rows, 'homeFromGridW')
  return {
    solarWh: integrateWh(rows, 'pvW'),
    fromPvWh,
    fromBatteryWh,
    fromGridWh,
    houseWh: fromPvWh + fromBatteryWh + fromGridWh,
  }
}

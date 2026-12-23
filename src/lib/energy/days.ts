import type { LogRow } from '../integrations/adapters/kostal/logdata'
import type { OwnerSettings } from '../settings'
import { detectNightCharging } from './car'
import { berlinDate } from './dates'

export interface TimedLogRow extends LogRow {
  /** Seconds this row's mean power covers. */
  seconds: number
}

export interface DayTotals {
  date: string
  rows: number
  /** Share of the day the log covers (0..1). */
  coverage: number
  solarWh: number
  houseWh: number
  houseFromPvWh: number
  houseFromBatteryWh: number
  houseFromGridWh: number
  /** House from grid plus grid charging of the battery (matched EnergyHomeGrid + EnergyChargeGrid to 0.12 %). */
  boughtWh: number
  batteryInWh: number
  batteryOutWh: number
  carEstWh: number
  /** AC output minus house from inverter, clamped per row. Did not match the stats in November; not shown. */
  exportCandidateWh: number
}

const NOMINAL_INTERVAL_S = 300
const MAX_INTERVAL_S = 450

// A row holds the mean power since the previous row. After a gap only the row's own slot is known.
export function assignSeconds(rows: LogRow[]): TimedLogRow[] {
  return rows.map((row, i) => {
    const dt = i === 0 ? NOMINAL_INTERVAL_S : (row.t.getTime() - rows[i - 1].t.getTime()) / 1000
    return { ...row, seconds: dt <= 0 || dt > MAX_INTERVAL_S ? NOMINAL_INTERVAL_S : dt }
  })
}

// The row logged at 00:00:07 averages 23:55–00:00, so a row belongs to the day of its interval's middle.
export function groupByBerlinDay<T extends TimedLogRow>(rows: T[]): Map<string, T[]> {
  const days = new Map<string, T[]>()
  for (const row of rows) {
    const day = berlinDate(new Date(row.t.getTime() - (row.seconds * 1000) / 2))
    const list = days.get(day)
    if (list) list.push(row)
    else days.set(day, [row])
  }
  return days
}

export function dayTotals(date: string, rows: TimedLogRow[], settings: OwnerSettings): DayTotals {
  const t: DayTotals = {
    date,
    rows: rows.length,
    coverage: 0,
    solarWh: 0,
    houseWh: 0,
    houseFromPvWh: 0,
    houseFromBatteryWh: 0,
    houseFromGridWh: 0,
    boughtWh: 0,
    batteryInWh: 0,
    batteryOutWh: 0,
    carEstWh: 0,
    exportCandidateWh: 0,
  }
  let seconds = 0
  for (const r of rows) {
    const h = r.seconds / 3600
    seconds += r.seconds
    const pv = r.homeFromPvW ?? 0
    const bat = r.homeFromBatteryW ?? 0
    const grid = r.homeFromGridW ?? 0
    const ac = r.acW ?? 0
    t.solarWh += (r.pvW ?? 0) * h
    t.houseFromPvWh += pv * h
    t.houseFromBatteryWh += bat * h
    t.houseFromGridWh += grid * h
    t.boughtWh += (grid + Math.max(0, -ac)) * h
    t.batteryInWh += Math.max(0, -(r.batteryW ?? 0)) * h
    t.batteryOutWh += Math.max(0, r.batteryW ?? 0) * h
    t.exportCandidateWh += Math.max(0, ac - bat - pv) * h
  }
  t.houseWh = t.houseFromPvWh + t.houseFromBatteryWh + t.houseFromGridWh
  t.coverage = Math.min(1, seconds / 86400)
  const house = rows.map((r) => ({ t: r.t, houseW: r.houseW ?? sumOrNull(r.homeFromPvW, r.homeFromBatteryW, r.homeFromGridW) }))
  t.carEstWh = detectNightCharging(house, settings).carWh
  return t
}

function sumOrNull(...values: (number | null)[]): number | null {
  return values.every((v) => v === null) ? null : values.reduce<number>((s, v) => s + (v ?? 0), 0)
}

export interface PeriodTotals {
  days: number
  solarWh: number
  houseWh: number
  houseFromPvWh: number
  houseFromBatteryWh: number
  houseFromGridWh: number
  boughtWh: number
  batteryInWh: number
  batteryOutWh: number
  carEstWh: number
  fedInWh: number
  selfSufficiencyPercent: number | null
}

const SUMMED = [
  'solarWh',
  'houseWh',
  'houseFromPvWh',
  'houseFromBatteryWh',
  'houseFromGridWh',
  'boughtWh',
  'batteryInWh',
  'batteryOutWh',
  'carEstWh',
] as const

export function sumDays(days: DayTotals[]): PeriodTotals {
  const p = Object.fromEntries(SUMMED.map((k) => [k, days.reduce((s, d) => s + d[k], 0)])) as Record<
    (typeof SUMMED)[number],
    number
  >
  return {
    ...p,
    days: days.length,
    // Year to date this matched Yield − EnergyHomePv − EnergyHomeBat within 0.5 %; a single winter fortnight was off by 15 % of a tiny amount.
    fedInWh: days.reduce((s, d) => s + d.exportCandidateWh, 0),
    // Same definition as the inverter's Autarky: share of the house not taken from the grid.
    selfSufficiencyPercent: p.houseWh > 0 ? (1 - p.houseFromGridWh / p.houseWh) * 100 : null,
  }
}

export function byMonth(days: DayTotals[]): (PeriodTotals & { month: string })[] {
  const groups = new Map<string, DayTotals[]>()
  for (const d of days) {
    const m = d.date.slice(0, 7)
    groups.set(m, [...(groups.get(m) ?? []), d])
  }
  return Array.from(groups.entries())
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([month, list]) => ({ month, ...sumDays(list) }))
}

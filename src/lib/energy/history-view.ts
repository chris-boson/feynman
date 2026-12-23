import { shiftDate } from './dates'
import { byMonth, type DayTotals } from './days'

export type PeriodView = 'week' | 'month' | 'year'

export interface PeriodRange {
  from: string
  to: string
  label: string
}

const fmt = (date: string, opts: Intl.DateTimeFormatOptions) =>
  new Intl.DateTimeFormat('en-GB', { timeZone: 'UTC', ...opts }).format(new Date(`${date}T12:00:00Z`))

function monthStart(date: string, monthsBack: number): string {
  const d = new Date(`${date.slice(0, 7)}-01T12:00:00Z`)
  d.setUTCMonth(d.getUTCMonth() - monthsBack)
  return d.toISOString().slice(0, 10)
}

/** `offset` 0 is the period ending with `lastDay`; 1 the one before, and so on. */
export function periodRange(view: PeriodView, offset: number, lastDay: string): PeriodRange {
  if (view === 'year') {
    const to = offset === 0 ? lastDay : shiftDate(monthStart(lastDay, 12 * offset - 1), -1)
    const from = monthStart(lastDay, 12 * offset + 11)
    return { from, to, label: `${fmt(from, { month: 'short', year: 'numeric' })} – ${fmt(to, { month: 'short', year: 'numeric' })}` }
  }
  const length = view === 'week' ? 7 : 30
  const to = shiftDate(lastDay, -length * offset)
  const from = shiftDate(to, -(length - 1))
  const sameMonth = from.slice(0, 7) === to.slice(0, 7)
  const label = sameMonth
    ? `${fmt(from, { day: 'numeric' })} – ${fmt(to, { day: 'numeric', month: 'short', year: 'numeric' })}`
    : `${fmt(from, { day: 'numeric', month: 'short' })} – ${fmt(to, { day: 'numeric', month: 'short', year: 'numeric' })}`
  return { from, to, label }
}

// Berlin offset at a given instant, in ms (positive east of UTC).
function berlinOffsetMs(at: number): number {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: 'Europe/Berlin',
    hourCycle: 'h23',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  }).formatToParts(at)
  const get = (t: string) => Number(parts.find((p) => p.type === t)!.value)
  return Date.UTC(get('year'), get('month') - 1, get('day'), get('hour'), get('minute')) - Math.floor(at / 60000) * 60000
}

function berlinMidnight(date: string): number {
  const guess = Date.parse(`${date}T00:00:00Z`)
  return guess - berlinOffsetMs(guess - berlinOffsetMs(guess))
}

export function dayDomain(date: string): [number, number] {
  return [berlinMidnight(date), berlinMidnight(shiftDate(date, 1))]
}

export function dayTicks(date: string): number[] {
  const [start, end] = dayDomain(date)
  const ticks: number[] = []
  for (let h = 0; h <= 24; h += 3) {
    // Wall-clock hours: on the DST day 03:00 is only two hours after midnight.
    const t = berlinMidnight(date) + h * 3600000
    const corrected = t - (berlinOffsetMs(t) - berlinOffsetMs(start))
    if (corrected <= end) ticks.push(corrected)
  }
  return ticks
}

export interface Bar {
  key: string
  label: string
  days: number
  solar: number | null
  fromPv: number | null
  fromBattery: number | null
  fromGrid: number | null
  bought: number | null
  fedIn: number | null
  car: number | null
}

const kwh = (wh: number) => Math.round(wh / 100) / 10

export function toBars(view: PeriodView, days: DayTotals[], range: PeriodRange): Bar[] {
  if (view === 'year') {
    const months = new Map(byMonth(days).map((m) => [m.month, m]))
    const bars: Bar[] = []
    for (let i = 11; i >= 0; i--) {
      const key = monthStart(range.to, i).slice(0, 7)
      const m = months.get(key)
      bars.push({
        key,
        label: fmt(`${key}-01`, { month: 'short' }),
        days: m?.days ?? 0,
        solar: m ? kwh(m.solarWh) : null,
        fromPv: m ? kwh(m.houseFromPvWh) : null,
        fromBattery: m ? kwh(m.houseFromBatteryWh) : null,
        fromGrid: m ? kwh(m.houseFromGridWh) : null,
        bought: m ? kwh(m.boughtWh) : null,
        fedIn: m ? kwh(m.fedInWh) : null,
        car: m ? kwh(m.carEstWh) : null,
      })
    }
    return bars
  }
  const byDate = new Map(days.map((d) => [d.date, d]))
  const bars: Bar[] = []
  for (let date = range.from; date <= range.to; date = shiftDate(date, 1)) {
    const d = byDate.get(date)
    bars.push({
      key: date,
      label: view === 'week' ? fmt(date, { weekday: 'short', day: 'numeric' }) : fmt(date, { day: 'numeric' }),
      days: d ? 1 : 0,
      solar: d ? kwh(d.solarWh) : null,
      fromPv: d ? kwh(d.houseFromPvWh) : null,
      fromBattery: d ? kwh(d.houseFromBatteryWh) : null,
      fromGrid: d ? kwh(d.houseFromGridWh) : null,
      bought: d ? kwh(d.boughtWh) : null,
      fedIn: d ? kwh(d.exportCandidateWh) : null,
      car: d ? kwh(d.carEstWh) : null,
    })
  }
  return bars
}

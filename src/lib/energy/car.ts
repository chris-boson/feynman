import type { OwnerSettings } from '../settings'

export interface CarEstimate {
  charging: boolean
  /** Estimated charging power: the load above the house base, after the heating rod. */
  w: number | null
}

// Until the car has an adapter: a load this large after removing the rod is taken as the car.
export function inferCarLive(homeW: number | null, rodW: number | null, settings: OwnerSettings): CarEstimate {
  if (homeW === null) return { charging: false, w: null }
  const candidate = homeW - (rodW ?? 0)
  if (candidate <= settings.car.detectAboveW) return { charging: false, w: null }
  return { charging: true, w: Math.max(0, candidate - settings.house.baseLoadW) }
}

export interface HouseRow {
  t: Date
  houseW: number | null
}

const NOMINAL_INTERVAL_S = 300
const MAX_INTERVAL_S = 450
// Three rows = 15 minutes; shorter peaks are ovens and kettles, not the car.
const MIN_BLOCK_ROWS = 3
const NIGHT_END_HOUR = 6

const berlinHour = (ms: number) =>
  Number(new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/Berlin', hour: '2-digit', hourCycle: 'h23' }).format(ms))

/**
 * The heating rod keeps no history, so only the night window, when the car charges on the
 * night tariff and the rod has no surplus to chase, can be attributed to the car.
 */
export function detectNightCharging<T extends HouseRow>(rows: T[], settings: OwnerSettings): { carRows: T[]; carWh: number } {
  const carRows: T[] = []
  let carWh = 0
  let block: { row: T; seconds: number }[] = []

  const flush = () => {
    if (block.length >= MIN_BLOCK_ROWS) {
      for (const { row, seconds } of block) {
        carRows.push(row)
        carWh += ((row.houseW as number) - settings.house.baseLoadW) * (seconds / 3600)
      }
    }
    block = []
  }

  rows.forEach((row, i) => {
    const dt = i === 0 ? NOMINAL_INTERVAL_S : (row.t.getTime() - rows[i - 1].t.getTime()) / 1000
    const gap = dt > MAX_INTERVAL_S
    const seconds = gap || dt <= 0 ? NOMINAL_INTERVAL_S : dt
    // A row is the mean of the interval before it; judge the window by that interval's middle.
    const night = berlinHour(row.t.getTime() - (seconds * 1000) / 2) < NIGHT_END_HOUR
    if (gap) flush()
    if (night && row.houseW !== null && row.houseW > settings.car.detectAboveW) block.push({ row, seconds })
    else flush()
  })
  flush()
  return { carRows, carWh }
}

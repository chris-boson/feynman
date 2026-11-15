import type { OwnerSettings } from '../settings'
import { inferCarLive, type CarEstimate } from './car'
import { formatW } from './format'

export interface NowInput {
  solarW: number | null
  homeW: number | null
  /** Kostal Grid_P: positive = import (verified), negative = export (assumed). */
  gridW: number | null
  /** Kostal battery P: positive = discharging. */
  batteryW: number | null
  socPercent: number | null
  batteryCapacityWh: number | null
  homeFromPvW: number | null
  homeFromBatteryW: number | null
  homeFromGridW: number | null
  pvToBatteryW: number | null
  gridToBatteryW: number | null
  batteryToGridW: number | null
  /** Null when the rod is offline or not configured. */
  rodW: number | null
}

export type NodeId = 'solar' | 'battery' | 'grid' | 'house' | 'rod' | 'car'

export interface Link {
  from: NodeId
  to: NodeId
  w: number
  est?: true
}

export interface NowModel {
  solarW: number | null
  homeW: number | null
  grid: { w: number | null; direction: 'import' | 'export' | 'idle' }
  battery: { w: number | null; direction: 'charging' | 'discharging' | 'idle'; soc: number | null; kwhLeft: number | null }
  rodW: number | null
  car: CarEstimate
  /** House minus rod minus car estimate. Not clamped: a negative value means Home_P excludes something. */
  restW: number | null
  links: Link[]
  /** Sources minus sinks when beyond inverter losses; null when the books balance. */
  unaccountedW: number | null
  sentence: string
}

// The heating rod regulates the grid point to about -50 W, so smaller grid readings are noise.
const ACTIVE_W = 100
// Lines thinner than this are not worth drawing.
const LINK_MIN_W = 30

const pos = (w: number | null) => Math.max(0, w ?? 0)

function direction<P extends string, N extends string>(w: number | null, positive: P, negative: N): P | N | 'idle' {
  if (w === null || Math.abs(w) < ACTIVE_W) return 'idle'
  return w > 0 ? positive : negative
}

function unaccounted(i: NowInput): number | null {
  if (i.solarW === null || i.homeW === null || i.gridW === null) return null
  const sources = pos(i.solarW) + pos(i.gridW) + pos(i.batteryW)
  const sinks = i.homeW + pos(-i.gridW) + pos(-(i.batteryW ?? 0))
  // DC/AC conversion loses a few percent of what passes through the inverter.
  const tolerance = 150 + 0.08 * (pos(i.solarW) + Math.abs(i.batteryW ?? 0))
  const diff = sources - sinks
  return Math.abs(diff) > tolerance ? diff : null
}

function links(i: NowInput, car: CarEstimate): Link[] {
  const exportW = pos(-(i.gridW ?? 0))
  const candidates: Link[] = [
    { from: 'solar', to: 'house', w: pos(i.homeFromPvW) },
    { from: 'solar', to: 'battery', w: pos(i.pvToBatteryW) },
    { from: 'solar', to: 'grid', w: Math.max(0, exportW - pos(i.batteryToGridW)) },
    { from: 'battery', to: 'house', w: pos(i.homeFromBatteryW) },
    { from: 'battery', to: 'grid', w: pos(i.batteryToGridW) },
    { from: 'grid', to: 'house', w: pos(i.homeFromGridW) },
    { from: 'grid', to: 'battery', w: pos(i.gridToBatteryW) },
    { from: 'house', to: 'rod', w: pos(i.rodW) },
  ]
  const result = candidates.filter((l) => l.w >= LINK_MIN_W)
  if (car.charging && car.w !== null && car.w >= LINK_MIN_W) result.push({ from: 'house', to: 'car', w: car.w, est: true })
  return result
}

function sentence(i: NowInput, now: Omit<NowModel, 'sentence'>): string {
  if (i.solarW === null && i.homeW === null && i.gridW === null) return 'No live values'
  const solarOn = pos(i.solarW) >= ACTIVE_W
  let primary: string
  if (now.grid.direction === 'export') primary = `Exporting ${formatW(now.grid.w)}`
  else if (now.grid.direction === 'import') primary = `Buying ${formatW(now.grid.w)} from the grid`
  else if (now.battery.direction === 'discharging') primary = solarOn ? 'Solar and battery cover the house' : 'Running on the battery'
  else primary = solarOn ? 'Running on solar' : 'Almost no power flowing'

  const extras: string[] = []
  if (now.car.charging) extras.push('car charging')
  if (now.battery.direction === 'charging') extras.push(`battery charging ${formatW(now.battery.w)}`)
  if (pos(now.rodW) >= ACTIVE_W) extras.push(`heating rod ${formatW(now.rodW)}`)
  return [primary, ...extras].join(', ')
}

export function computeNow(i: NowInput, settings: OwnerSettings): NowModel {
  const car = inferCarLive(i.homeW, i.rodW, settings)
  const model: Omit<NowModel, 'sentence'> = {
    solarW: i.solarW === null ? null : pos(i.solarW),
    homeW: i.homeW,
    grid: { w: i.gridW === null ? null : Math.abs(i.gridW), direction: direction(i.gridW, 'import', 'export') },
    battery: {
      w: i.batteryW === null ? null : Math.abs(i.batteryW),
      direction: direction(i.batteryW, 'discharging', 'charging'),
      soc: i.socPercent,
      kwhLeft: i.socPercent !== null && i.batteryCapacityWh !== null ? (i.socPercent / 100) * (i.batteryCapacityWh / 1000) : null,
    },
    rodW: i.rodW,
    car,
    restW: i.homeW === null ? null : i.homeW - (i.rodW ?? 0) - (car.w ?? 0),
    links: links(i, car),
    unaccountedW: unaccounted(i),
  }
  return { ...model, sentence: sentence(i, model) }
}

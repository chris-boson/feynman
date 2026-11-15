export interface FlowInput {
  solarW: number | null
  homeW: number | null
  // Kostal sign conventions: grid positive = import, battery positive = discharge.
  gridW: number | null
  batteryW: number | null
  batterySoC: number | null
  rodW: number | null
}

export type GridDirection = 'import' | 'export' | 'idle'
export type BatteryDirection = 'charging' | 'discharging' | 'idle'

export interface Flows {
  solar: { w: number | null }
  grid: { w: number | null; direction: GridDirection }
  battery: { w: number | null; direction: BatteryDirection; soc: number | null }
  house: { totalW: number | null; rodW: number | null; otherW: number | null; splitAssumed: boolean }
}

// Below this the meters mostly show noise (the heating rod aims for -50 W at the grid point).
const IDLE_W = 10

const abs = (w: number | null) => (w === null ? null : Math.abs(w))

function direction<T extends string>(w: number | null, positive: T, negative: T): T | 'idle' {
  if (w === null || Math.abs(w) < IDLE_W) return 'idle'
  return w > 0 ? positive : negative
}

export function computeFlows(input: FlowInput): Flows {
  const { solarW, homeW, gridW, batteryW, batterySoC, rodW } = input
  const hasSplit = rodW !== null && homeW !== null

  return {
    solar: { w: solarW === null ? null : Math.max(0, solarW) },
    grid: { w: abs(gridW), direction: direction(gridW, 'import', 'export') },
    battery: { w: abs(batteryW), direction: direction(batteryW, 'discharging', 'charging'), soc: batterySoC },
    house: {
      totalW: homeW,
      rodW: hasSplit ? rodW : null,
      otherW: homeW === null ? null : hasSplit ? Math.max(0, homeW - rodW) : homeW,
      // Home_P including the rod is not yet verified on the device (docs/home-energy-plan.md, Unverified).
      splitAssumed: hasSplit,
    },
  }
}

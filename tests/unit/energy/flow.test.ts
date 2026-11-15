import { describe, it, expect } from 'vitest'
import { computeFlows, type FlowInput } from '@/lib/energy/flow'

const base: FlowInput = {
  solarW: 1425,
  homeW: 1824,
  gridW: 444,
  batteryW: -1,
  batterySoC: 5,
  rodW: null,
}

describe('computeFlows', () => {
  it('reads grid sign: positive is import, negative is export, small values are idle', () => {
    expect(computeFlows({ ...base, gridW: 444 }).grid).toEqual({ w: 444, direction: 'import' })
    expect(computeFlows({ ...base, gridW: -800 }).grid).toEqual({ w: 800, direction: 'export' })
    expect(computeFlows({ ...base, gridW: -2 }).grid.direction).toBe('idle')
  })

  it('reads battery sign: positive is discharge, negative is charge', () => {
    expect(computeFlows({ ...base, batteryW: 1335 }).battery).toMatchObject({ w: 1335, direction: 'discharging' })
    expect(computeFlows({ ...base, batteryW: -900 }).battery).toMatchObject({ w: 900, direction: 'charging' })
    expect(computeFlows({ ...base, batteryW: -1 }).battery.direction).toBe('idle')
  })

  it('treats negative PV readings (sensor noise at night) as zero', () => {
    expect(computeFlows({ ...base, solarW: -0.1 }).solar.w).toBe(0)
  })

  it('splits the house into heating rod and everything else', () => {
    const house = computeFlows({ ...base, homeW: 3000, rodW: 2000 }).house
    expect(house).toEqual({ totalW: 3000, rodW: 2000, otherW: 1000, splitAssumed: true })
  })

  it('never reports negative "everything else" when the rod reads above the house total', () => {
    expect(computeFlows({ ...base, homeW: 500, rodW: 700 }).house.otherW).toBe(0)
  })

  it('without a rod reading, everything else is the whole house', () => {
    expect(computeFlows({ ...base, rodW: null }).house).toEqual({
      totalW: 1824,
      rodW: null,
      otherW: 1824,
      splitAssumed: false,
    })
  })

  it('propagates missing values as null instead of guessing', () => {
    const flows = computeFlows({ ...base, homeW: null, gridW: null, batteryW: null })
    expect(flows.house.totalW).toBeNull()
    expect(flows.house.otherW).toBeNull()
    expect(flows.grid).toEqual({ w: null, direction: 'idle' })
    expect(flows.battery.w).toBeNull()
  })
})

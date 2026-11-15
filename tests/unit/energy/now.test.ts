import { describe, expect, it } from 'vitest'
import { computeNow, type NowInput } from '@/lib/energy/now'
import { defaultSettings } from '@/lib/settings'

const settings = defaultSettings() // car: min 4100, detect 3800; base load 250

// Real live sample (2026-11-15, late afternoon): battery covers part of the house, grid idle.
const afternoon: NowInput = {
  solarW: 425,
  homeW: 653,
  gridW: 0,
  batteryW: 271,
  socPercent: 7,
  batteryCapacityWh: 8760,
  homeFromPvW: 400.7,
  homeFromBatteryW: 251.3,
  homeFromGridW: 0,
  pvToBatteryW: 0,
  gridToBatteryW: 0,
  batteryToGridW: 0,
  rodW: 0,
}

// The night pattern from the log: car at about 8.4 kW, battery empty.
const nightCharging: NowInput = {
  ...afternoon,
  solarW: 0,
  homeW: 8650,
  gridW: 8650,
  batteryW: 0,
  homeFromPvW: 0,
  homeFromBatteryW: 0,
  homeFromGridW: 8650,
}

// A summer midday: exporting, battery charging, rod heating.
const sunny: NowInput = {
  solarW: 6800,
  homeW: 2900,
  gridW: -2300,
  batteryW: -1400,
  socPercent: 64,
  batteryCapacityWh: 8760,
  homeFromPvW: 2900,
  homeFromBatteryW: 0,
  homeFromGridW: 0,
  pvToBatteryW: 1400,
  gridToBatteryW: 0,
  batteryToGridW: 0,
  rodW: 2500,
}

describe('computeNow', () => {
  it('reads directions from the Kostal signs (grid + import, battery + discharge)', () => {
    const now = computeNow(sunny, settings)
    expect(now.grid).toEqual({ w: 2300, direction: 'export' })
    expect(now.battery).toMatchObject({ w: 1400, direction: 'charging', soc: 64 })
    expect(computeNow(nightCharging, settings).grid).toEqual({ w: 8650, direction: 'import' })
  })

  it('treats the rod regulation noise around the grid point as idle', () => {
    expect(computeNow({ ...afternoon, gridW: -63 }, settings).grid.direction).toBe('idle')
  })

  it('computes kWh left from SoC and the usable capacity', () => {
    expect(computeNow(afternoon, settings).battery.kwhLeft).toBeCloseTo(0.613, 3)
    expect(computeNow({ ...afternoon, batteryCapacityWh: null }, settings).battery.kwhLeft).toBeNull()
  })

  it('draws links from the inverter splits, plus solar to grid from the export', () => {
    const links = computeNow(sunny, settings).links
    expect(links).toEqual(
      expect.arrayContaining([
        { from: 'solar', to: 'house', w: 2900 },
        { from: 'solar', to: 'battery', w: 1400 },
        { from: 'solar', to: 'grid', w: 2300 },
        { from: 'house', to: 'rod', w: 2500 },
      ])
    )
    expect(links.find((l) => l.from === 'grid')).toBeUndefined()
  })

  it('leaves out links below the noise floor', () => {
    const links = computeNow(afternoon, settings).links
    expect(links.map((l) => `${l.from}>${l.to}`).sort()).toEqual(['battery>house', 'solar>house'])
  })

  it('estimates the car from house load minus the rod and marks the link as estimated', () => {
    const now = computeNow(nightCharging, settings)
    expect(now.car).toEqual({ charging: true, w: 8400 })
    expect(now.links).toContainEqual({ from: 'house', to: 'car', w: 8400, est: true })
    expect(now.restW).toBe(250)
  })

  it('does not take a heating rod at full power for the car', () => {
    const now = computeNow({ ...sunny, homeW: 3300, rodW: 3000 }, settings)
    expect(now.car.charging).toBe(false)
    expect(now.restW).toBe(300)
  })

  it('shows a negative rest of house instead of hiding it when the rod is not inside Home_P', () => {
    expect(computeNow({ ...sunny, homeW: 400, rodW: 2500 }, settings).restW).toBe(-2100)
  })

  it('reports power that does not balance, so a wrong sign or missing load is visible', () => {
    expect(computeNow(afternoon, settings).unaccountedW).toBeNull()
    expect(computeNow(sunny, settings).unaccountedW).toBeNull()
    // Grid sign flipped: 2.3 kW "import" while exporting.
    expect(computeNow({ ...sunny, gridW: 2300 }, settings).unaccountedW).toBeCloseTo(4800, -2)
  })

  describe('sentence', () => {
    it.each([
      [nightCharging, 'Buying 8.7 kW from the grid, car charging'],
      [sunny, 'Exporting 2.3 kW, battery charging 1.4 kW, heating rod 2.5 kW'],
      [afternoon, 'Solar and battery cover the house'],
      [{ ...afternoon, solarW: 0, homeFromPvW: 0, batteryW: 650 }, 'Running on the battery'],
      [{ ...afternoon, batteryW: 0, homeFromBatteryW: 0, homeW: 400 }, 'Running on solar'],
      [{ ...afternoon, solarW: 0, batteryW: 0, homeW: 420, gridW: 420 }, 'Buying 420 W from the grid'],
    ])('%#', (input, sentence) => {
      expect(computeNow(input, settings).sentence).toBe(sentence)
    })

    it('says so when the inverter has no values', () => {
      const empty = Object.fromEntries(Object.keys(afternoon).map((k) => [k, null])) as unknown as NowInput
      expect(computeNow(empty, settings).sentence).toBe('No live values')
    })
  })
})

import { describe, expect, it } from 'vitest'
import { computeSurplus } from '@/lib/energy/surplus'

const base = { solarW: 0, gridW: 0, batteryW: 0, rodW: 0, car: { charging: false, w: null }, minChargeW: 4100 }

describe('computeSurplus', () => {
  it('adds export, battery charging and the heating rod', () => {
    const s = computeSurplus({ ...base, solarW: 6800, gridW: -2300, batteryW: -1400, rodW: 2500 })
    expect(s.spareW).toBe(6200)
    expect(s.enough).toBe(true)
    expect(s.shortW).toBe(0)
  })

  it('says how much is missing to reach the car minimum', () => {
    const s = computeSurplus({ ...base, solarW: 2000, gridW: -900, batteryW: -600 })
    expect(s.spareW).toBe(1500)
    expect(s.enough).toBe(false)
    expect(s.shortW).toBe(2600)
  })

  it('never counts more than the panels produce (night rod boost, grid-charging battery)', () => {
    const s = computeSurplus({ ...base, solarW: 0, gridW: 3500, batteryW: -2000, rodW: 3000 })
    expect(s.spareW).toBe(0)
  })

  it('ignores import and battery discharge', () => {
    expect(computeSurplus({ ...base, solarW: 400, gridW: 300, batteryW: 500 }).spareW).toBe(0)
  })

  it('treats unknown inputs as zero but reports unknown when solar is unknown', () => {
    expect(computeSurplus({ ...base, solarW: 3000, gridW: -3000, batteryW: null, rodW: null }).spareW).toBe(3000)
    expect(computeSurplus({ ...base, solarW: null }).spareW).toBeNull()
  })

  it('while the car charges, tells how much of it runs on sun (imports and battery go to the car first)', () => {
    const s = computeSurplus({ ...base, solarW: 6000, gridW: 2500, batteryW: 0, car: { charging: true, w: 8400 } })
    expect(s.carCharging).toBe(true)
    expect(s.carFromSunW).toBe(5900)
    expect(s.carSunShare).toBeCloseTo(5900 / 8400)
  })

  it('a car charging fully on sun with export left over', () => {
    const s = computeSurplus({ ...base, solarW: 7000, gridW: -800, batteryW: 0, car: { charging: true, w: 4200 } })
    expect(s.carFromSunW).toBe(4200)
    expect(s.carSunShare).toBe(1)
    expect(s.spareW).toBe(800)
  })

  it('a car charging at night runs on 0 % sun', () => {
    const s = computeSurplus({ ...base, solarW: 0, gridW: 8650, car: { charging: true, w: 8400 } })
    expect(s.carSunShare).toBe(0)
  })
})

import { describe, expect, it } from 'vitest'
import { inferCarLive, detectNightCharging } from '@/lib/energy/car'
import { defaultSettings } from '@/lib/settings'

const settings = defaultSettings()

describe('inferCarLive', () => {
  it('detects the car above the threshold and estimates it as the load above the house base', () => {
    expect(inferCarLive(8650, 0, settings)).toEqual({ charging: true, w: 8400 })
  })
  it('subtracts the heating rod first', () => {
    expect(inferCarLive(3300, 3000, settings)).toEqual({ charging: false, w: null })
  })
  it('treats an unknown rod as off', () => {
    expect(inferCarLive(4500, null, settings).charging).toBe(true)
  })
  it('is off without a house reading', () => {
    expect(inferCarLive(null, 0, settings)).toEqual({ charging: false, w: null })
  })
})

// 2026-11-14 is a Saturday; Berlin is UTC+1 in November.
const at = (hhmm: string) => new Date(`2026-11-14T${hhmm}:00+01:00`)
const row = (hhmm: string, houseW: number) => ({ t: at(hhmm), houseW })

describe('detectNightCharging', () => {
  it('labels a sustained block above the threshold between 00:00 and 06:00 and integrates it above the base load', () => {
    const rows = [
      row('00:55', 230),
      row('01:00', 8600),
      row('01:05', 8650),
      row('01:10', 8650),
      row('01:15', 8650),
      row('01:20', 240),
    ]
    const result = detectNightCharging(rows, settings)
    expect(result.carRows.map((r) => r.t.toISOString())).toEqual(
      [at('01:00'), at('01:05'), at('01:10'), at('01:15')].map((d) => d.toISOString())
    )
    // Each row is the mean of the 5 minutes before it.
    expect(result.carWh).toBeCloseTo(((8600 + 8650 * 3 - 4 * 250) * 300) / 3600, 0)
  })

  it('ignores short spikes', () => {
    const rows = [row('02:00', 200), row('02:05', 8600), row('02:10', 8600), row('02:15', 200)]
    expect(detectNightCharging(rows, settings).carWh).toBe(0)
  })

  it('never labels daytime loads as car, however large', () => {
    const rows = ['13:00', '13:05', '13:10', '13:15', '13:20'].map((t) => row(t, 9000))
    expect(detectNightCharging(rows, settings).carWh).toBe(0)
  })

  it('does not stretch a row across a gap in the log', () => {
    const rows = [row('01:00', 8600), row('01:05', 8600), row('01:10', 8600), row('03:00', 8600)]
    const result = detectNightCharging(rows, settings)
    expect(result.carWh).toBeCloseTo((3 * 8350 * 300) / 3600, 0)
  })
})

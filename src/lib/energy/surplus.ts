import type { CarEstimate } from './car'

export interface SurplusInput {
  solarW: number | null
  gridW: number | null
  batteryW: number | null
  rodW: number | null
  car: CarEstimate
  minChargeW: number
}

export interface Surplus {
  /** Solar the house is not using: export plus what the battery and heating rod absorb. */
  spareW: number | null
  minChargeW: number
  enough: boolean
  shortW: number
  carCharging: boolean
  carW: number | null
  carFromSunW: number | null
  carSunShare: number | null
}

const pos = (w: number | null) => Math.max(0, w ?? 0)

export function computeSurplus({ solarW, gridW, batteryW, rodW, car, minChargeW }: SurplusInput): Surplus {
  // Capped at production: a grid-charging battery or a night boost of the rod is not spare sun.
  const spareW = solarW === null ? null : Math.min(pos(solarW), pos(-(gridW ?? 0)) + pos(-(batteryW ?? 0)) + pos(rodW))
  // The car is the load the owner switches, so imports and battery discharge are charged to it first.
  const carFromSunW =
    car.charging && car.w !== null && car.w > 0
      ? Math.min(car.w, Math.max(0, car.w - pos(gridW) - pos(batteryW)))
      : null
  return {
    spareW,
    minChargeW,
    enough: spareW !== null && spareW >= minChargeW,
    shortW: spareW === null ? minChargeW : Math.max(0, minChargeW - spareW),
    carCharging: car.charging,
    carW: car.charging ? car.w : null,
    carFromSunW,
    carSunShare: carFromSunW !== null && car.w ? carFromSunW / car.w : null,
  }
}

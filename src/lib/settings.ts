import { z } from 'zod'

export const ownerSettingsSchema = z
  .object({
    car: z
      .object({
        // The charger cannot go below about 4 kW; at night it draws about 8.4 kW.
        minChargeW: z.number().positive().default(4100),
        // House load minus heating rod above this is taken as "car charging" until the car has an adapter.
        detectAboveW: z.number().positive().default(3000),
      })
      .default({}),
    house: z
      .object({
        // Typical load without car and heating rod; only used to estimate the car's share.
        baseLoadW: z.number().nonnegative().default(500),
      })
      .default({}),
  })
  .refine((s) => s.car.detectAboveW < s.car.minChargeW, {
    message: 'car.detectAboveW must be below car.minChargeW, or a car charging at minimum power goes unseen',
    path: ['car', 'detectAboveW'],
  })

export type OwnerSettings = z.infer<typeof ownerSettingsSchema>

export function defaultSettings(): OwnerSettings {
  return ownerSettingsSchema.parse({})
}

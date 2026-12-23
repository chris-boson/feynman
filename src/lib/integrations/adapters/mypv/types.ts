import { z } from 'zod'
import type { IntegrationState } from '../../types'
import { lanHostSchema } from '../host-guard'

export const MYPV_DEFAULT_POLL_INTERVAL_MS = 10000

export const myPvConfigSchema = z.object({
  host: lanHostSchema('Heating rod hostname or IP address'),
  pollIntervalMs: z
    .number()
    .int()
    .min(2000)
    .max(3600000)
    .default(MYPV_DEFAULT_POLL_INTERVAL_MS)
    .optional()
    .describe('Poll interval in milliseconds'),
})

export type MyPvConfig = z.infer<typeof myPvConfigSchema>

// The device sends JSON null and the string "null" for absent values, so every field is loosely typed.
export interface MyPvDeviceInfo {
  device?: unknown
  fwversion?: unknown
  [key: string]: unknown
}

export interface MyPvData {
  device?: unknown
  fwversion?: unknown
  status?: unknown
  power?: unknown
  boostpower?: unknown
  temp1?: unknown
  ww1target?: unknown
  boostactive?: unknown
  blockactive?: unknown
  ctrlstate?: unknown
  surplus?: unknown
  [key: string]: unknown
}

export interface MyPvState extends IntegrationState {
  powerW: number | null
  boostPowerW: number | null
  waterTempC: number | null
  targetTempC: number | null
  // False until the owner confirms the tenths-of-°C scale against the device display.
  tempScaleVerified: false
  boostActive: boolean | null
  blockActive: boolean | null
  // Meaning of the codes is only documented for other my-PV models.
  statusCode: number | null
  controlState: string | null
  // The rod's own reading of the Kostal grid meter (its regulation input).
  surplusW: number | null
  deviceModel: string | null
  firmware: string | null
  unavailableFields: string[]
}

import { z } from 'zod'
import type { IntegrationState } from '../../types'
import { lanHostSchema } from '../host-guard'

// Optolink reads are slow (4800 baud) and boiler values change slowly; ten GETs per poll need not run often.
export const VIESSMANN_DEFAULT_POLL_INTERVAL_MS = 30000

export const viessmannConfigSchema = z.object({
  host: lanHostSchema('ESPHome Optolink bridge hostname or IP address'),
  pollIntervalMs: z
    .number()
    .int()
    .min(5000)
    .max(3600000)
    .default(VIESSMANN_DEFAULT_POLL_INTERVAL_MS)
    .optional()
    .describe('Poll interval in milliseconds'),
})

export type ViessmannConfig = z.infer<typeof viessmannConfigSchema>

export type EspHomeDomain = 'sensor' | 'binary_sensor' | 'text_sensor'

// The contract with the bridge's ESPHome YAML (docs/spikes/viessmann.md). Lower-case snake_case names
// read the same under ESPHome's legacy object_id URLs and the newer name-based URLs.
export const VIESSMANN_ENTITIES = {
  boilerTempC: { domain: 'sensor', name: 'boiler_temperature' },
  hotWaterTempC: { domain: 'sensor', name: 'hot_water_temperature' },
  outsideTempC: { domain: 'sensor', name: 'outside_temperature' },
  burnerOn: { domain: 'binary_sensor', name: 'burner_active' },
  modulationPercent: { domain: 'sensor', name: 'burner_modulation' },
  burnerHours: { domain: 'sensor', name: 'burner_hours' },
  burnerStarts: { domain: 'sensor', name: 'burner_starts' },
  operatingMode: { domain: 'text_sensor', name: 'operating_mode' },
  flowTempC: { domain: 'sensor', name: 'heating_flow_temperature' },
  pumpOn: { domain: 'binary_sensor', name: 'heating_pump_active' },
} as const satisfies Record<string, { domain: EspHomeDomain; name: string }>

export type ViessmannField = keyof typeof VIESSMANN_ENTITIES

// ESPHome web_server REST response; sensors carry a float `value`, binary sensors a boolean, text sensors a string.
export interface EspHomeEntityResponse {
  id?: unknown
  state?: unknown
  value?: unknown
  [key: string]: unknown
}

export type ViessmannEntities = Record<ViessmannField, EspHomeEntityResponse | null>

export interface ViessmannState extends IntegrationState {
  boilerTempC: number | null
  hotWaterTempC: number | null
  outsideTempC: number | null
  burnerOn: boolean | null
  // Single-stage oil burners have no modulation datapoint; expect null there.
  modulationPercent: number | null
  burnerHours: number | null
  burnerStarts: number | null
  // Whatever text the bridge YAML maps the controller's mode code to.
  operatingMode: string | null
  flowTempC: number | null
  pumpOn: boolean | null
  // False until a reading has been compared with the boiler's own display.
  hardwareVerified: false
  unavailableFields: string[]
}

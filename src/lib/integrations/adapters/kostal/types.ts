import { z } from 'zod'
import type { IntegrationState } from '../../types'
import { lanHostSchema } from '../host-guard'

export const kostalConfigSchema = z.object({
  host: lanHostSchema('Inverter hostname or IP address'),
  password: z
    .string()
    .default('')
    .describe('Inverter password (leave empty for default)'),
  pollIntervalMs: z
    .number()
    .int()
    .min(1000)
    .max(3600000)
    .default(5000)
    .optional()
    .describe('Poll interval in milliseconds'),
})

export type KostalConfig = z.infer<typeof kostalConfigSchema>

// All energy values are Wh for the current local day, as reported by scb:statistic:EnergyFlow.
export interface KostalEnergyStats {
  // EnergyPv1 + EnergyPv2: what the panels produced. Not the same as Yield.
  solarTodayWh: number | null
  // Inverter AC output; smaller than solarTodayWh because battery charging bypasses it.
  yieldTodayWh: number | null
  homeConsumptionTodayWh: number | null
  homeFromPvTodayWh: number | null
  homeFromBatteryTodayWh: number | null
  homeFromGridTodayWh: number | null
  // Yield - EnergyHomePv - EnergyHomeBat.
  gridFeedInTodayWh: number | null
  // EnergyHomeGrid + EnergyChargeGrid: everything bought, including grid charging of the battery.
  gridImportTodayWh: number | null
  batteryChargeTodayWh: number | null
  batteryFromGridTodayWh: number | null
  batteryDischargeTodayWh: number | null
  autarkyPercent: number | null
  ownConsumptionRatePercent: number | null
}

export interface KostalState extends IntegrationState {
  // pv1.P + pv2.P (DC). Dc_P is not used because it also counts battery discharge.
  solarProductionW: number | null
  pvStringsW: number[]
  // Home_P; assumed to include the heating rod and the car (unverified).
  homeConsumptionW: number | null
  homeFromPvW: number | null
  homeFromBatteryW: number | null
  homeFromGridW: number | null
  pvToBatteryW: number | null
  gridToBatteryW: number | null
  batteryToGridW: number | null
  // Positive = import from grid (verified); negative = export (inferred).
  gridPowerW: number | null
  batterySoC: number | null
  // Positive = discharging (verified against HomeBat_P); negative = charging.
  batteryPowerW: number | null
  // WorkCapacity: usable energy at 100 % SoC.
  batteryCapacityWh: number | null
  batteryInstalled: boolean
  unavailableFields: string[]
  energyStats: KostalEnergyStats | null
}

export interface Session {
  sessionId: string
  createdAt: Date
}

export interface ScramAuthContext {
  clientNonce: string
  transactionId: string
  saltedPassword: Buffer
  authMsg: string
  clientKey: Buffer
  storedKey: Buffer
}

export interface PollingState {
  pollingTimer: ReturnType<typeof setInterval> | null
  consecutiveFailures: number
  diagnosticThreshold: number
}

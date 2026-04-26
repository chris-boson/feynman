import { z } from 'zod'
import type { IntegrationState } from '../../types'

const isSSRFSafe = (host: string): boolean => {
  // Reject loopback (127.x.x.x) and link-local (169.254.x.x)
  return !/^(127\.|169\.254\.)/.test(host)
}

export const kostalConfigSchema = z.object({
  host: z
    .string()
    .min(1, 'Host is required')
    .refine(isSSRFSafe, { message: 'Host must not be a loopback or link-local address' })
    .describe('Inverter hostname or IP address'),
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

export interface KostalState extends IntegrationState {
  solarProductionW: number | null
  homeConsumptionW: number | null
  gridPowerW: number | null
  batterySoC: number | null
  batteryPowerW: number | null
  batteryInstalled: boolean
  unavailableFields: string[]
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

import { z } from 'zod'
import { BaseAdapter } from '../base'
import {
  AdapterCapabilities,
  AdapterCategory,
  ConnectionStatus,
  ErrorCode,
  IntegrationError,
  IntegrationState,
} from '../../types'
import { createPoller, type Poller } from '../polling'
import { PorscheSession } from './auth'
import { PorscheClient } from './client'
import {
  PORSCHE_DEFAULT_POLL_INTERVAL_MS,
  porscheConfigSchema,
  type PorscheChargingProfileSummary,
  type PorscheConfig,
  type PorscheCredentials,
  type PorscheOverview,
  type PorscheState,
} from './types'

const asNumber = (value: unknown): number | null => (typeof value === 'number' && Number.isFinite(value) ? value : null)

const asString = (value: unknown): string | null => (typeof value === 'string' && value !== '' ? value : null)

const asBoolean = (value: unknown): boolean | null => (typeof value === 'boolean' ? value : null)

const asRecord = (value: unknown): Record<string, unknown> | null =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? (value as Record<string, unknown>) : null

// Status values from ha-porscheconnect's translations. Which ones imply a plugged-in cable is our inference.
const CHARGING_STATUSES = new Set(['CHARGING', 'INSTANT_CHARGING', 'INITIALISING'])
const PLUGGED_NOT_CHARGING_STATUSES = new Set([
  'NOT_CHARGING',
  'CHARGING_PAUSED',
  'CHARGING_COMPLETED',
  'CHARGING_ERROR',
])
const NOT_CHARGING_STATUSES = new Set([
  'NOT_CHARGING',
  'CHARGING_PAUSED',
  'CHARGING_COMPLETED',
  'CHARGING_ERROR',
  'NOT_PLUGGED',
  'CHARGING_STOPPED',
  'OFF',
])
const CLIMATE_ON_STATUSES = new Set(['HEATING', 'COOLING', 'ON'])

function measurementMap(overview: PorscheOverview): Map<string, Record<string, unknown>> {
  const map = new Map<string, Record<string, unknown>>()
  for (const m of overview.measurements ?? []) {
    const key = asString(m?.key)
    const value = asRecord(m?.value)
    if (key && value && m.status?.isEnabled !== false) map.set(key, value)
  }
  return map
}

function pluggedInFrom(status: string | null): boolean | null {
  if (status === null) return null
  if (status === 'NOT_PLUGGED') return false
  if (CHARGING_STATUSES.has(status) || PLUGGED_NOT_CHARGING_STATUSES.has(status)) return true
  return null
}

function chargingFrom(status: string | null): boolean | null {
  if (status === null) return null
  if (CHARGING_STATUSES.has(status)) return true
  if (NOT_CHARGING_STATUSES.has(status)) return false
  return null
}

function activeProfileFrom(profiles: Record<string, unknown> | undefined): PorscheChargingProfileSummary | null {
  const list = Array.isArray(profiles?.list) ? profiles.list : []
  const active = list.map(asRecord).find((p) => p?.isEnabled === true)
  if (!active) return null
  const id = typeof active.id === 'number' || typeof active.id === 'string' ? active.id : null
  return { id, minSocPercent: asNumber(active.minSoc) }
}

export function mapPorscheOverview(overview: PorscheOverview): PorscheState {
  const m = measurementMap(overview)
  const summary = m.get('CHARGING_SUMMARY') ?? {}
  const rate = m.get('CHARGING_RATE')
  const hvac = m.get('HVAC_SUMMARY') ?? {}

  const chargingStatus = asString(summary.status)
  const charging = chargingFrom(chargingStatus)
  const chargingMode = asString(summary.mode)

  // Precedence follows pyporscheconnectapi: newer cars report targetSoC directly, older ones inside the
  // active profile, cars using departures in CHARGING_SETTINGS.
  const targetSocPercent =
    asNumber(summary.targetSoC) ??
    asNumber(asRecord(summary.chargingProfile)?.minSoC) ??
    asNumber(m.get('CHARGING_SETTINGS')?.targetSoc)

  // Newer payloads carry chargingPowerkW next to a chargingPower that stays 0 (ha-porscheconnect#472).
  let chargingPowerKw = rate ? (asNumber(rate.chargingPowerkW) ?? asNumber(rate.chargingPower)) : null
  if (rate && chargingPowerKw === null && charging === false) chargingPowerKw = 0

  const directCharging = asBoolean(m.get('DIRECT_CHARGING')?.isActive)
  const kelvin = asNumber(hvac.targetTemperature)
  const hvacStatus = asString(hvac.status)
  const endsAt = asString(summary.targetDateTimeWithOffset)

  const fields = {
    socPercent: asNumber(m.get('BATTERY_LEVEL')?.percent),
    electricRangeKm: asNumber(m.get('E_RANGE')?.kilometers),
    chargingStatus,
    pluggedIn: pluggedInFrom(chargingStatus),
    charging,
    chargingPowerKw,
    chargingMode,
    directChargingActive: directCharging ?? (chargingMode === null ? null : chargingMode === 'DIRECT'),
    targetSocPercent,
    chargingEndsAt: endsAt && !Number.isNaN(Date.parse(endsAt)) ? endsAt : null,
    activeChargingProfile: activeProfileFrom(m.get('CHARGING_PROFILES')),
    climatisationActive: hvacStatus === null ? null : CLIMATE_ON_STATUSES.has(hvacStatus),
    climatisationTargetC: kelvin === null ? null : Math.round((kelvin - 273.15) * 10) / 10,
    vehicleReportedAt: asString(m.get('GLOBAL_TIMESTAMP')?.timestamp),
    remoteAccessEnabled: asBoolean(m.get('REMOTE_ACCESS_AUTHORIZATION')?.isEnabled),
    privacyMode: asBoolean(m.get('GLOBAL_PRIVACY_MODE')?.isEnabled),
    modelName: asString(overview.modelName),
    modelYear: asString(overview.modelType?.year) ?? asNumber(overview.modelType?.year)?.toString() ?? null,
  }
  const unavailableFields = Object.entries(fields)
    .filter(([, value]) => value === null)
    .map(([name]) => name)

  return {
    online: true,
    lastUpdated: new Date(),
    ...fields,
    fieldMappingVerified: false,
    unavailableFields,
  }
}

export interface PorscheAdapterDeps {
  fetch?: typeof fetch
  sleep?: (ms: number) => Promise<void>
  env?: Record<string, string | undefined>
}

export function porscheCredentialsFromEnv(
  env: Record<string, string | undefined> = process.env
): PorscheCredentials | null {
  const email = env.PORSCHE_EMAIL?.trim()
  const password = env.PORSCHE_PASSWORD
  if (!email || !password || !password.trim()) return null
  return { email, password }
}

export class PorscheAdapter extends BaseAdapter<PorscheConfig> {
  readonly id = 'porsche'
  readonly name = 'Porsche Taycan'
  readonly description = 'Porsche Connect (unofficial app API): charge level, plug and charging state (read-only)'
  readonly category: AdapterCategory = 'vehicle'
  readonly configSchema = porscheConfigSchema as unknown as z.ZodObject<z.ZodRawShape>

  readonly capabilities: AdapterCapabilities = {
    canFetchState: true,
    canSendCommands: false,
    canSubscribe: false,
    pollInterval: PORSCHE_DEFAULT_POLL_INTERVAL_MS,
  }

  private poller: Poller | null = null
  private client: PorscheClient | null = null
  private vin: string | null = null

  constructor(private readonly deps: PorscheAdapterDeps = {}) {
    super()
  }

  async connect(config: PorscheConfig): Promise<void> {
    await this.disconnect()
    const validated = this.validateConfig(config)
    const credentials =
      validated.email && validated.password
        ? { email: validated.email, password: validated.password }
        : porscheCredentialsFromEnv(this.deps.env ?? process.env)
    if (!credentials) {
      throw new IntegrationError(
        ErrorCode.INVALID_CONFIG,
        'No Porsche credentials: set PORSCHE_EMAIL and PORSCHE_PASSWORD in the server environment',
        { recoverable: false }
      )
    }

    const session = new PorscheSession({
      ...credentials,
      fetch: this.deps.fetch,
      sleep: this.deps.sleep,
    })
    const client = new PorscheClient(session, this.deps.fetch)
    const vin = await this.selectVehicle(client, validated.vin)

    this.config = validated
    this.client = client
    this.vin = vin
    this.poller = createPoller({
      intervalMs: validated.pollIntervalMs ?? PORSCHE_DEFAULT_POLL_INTERVAL_MS,
      fetch: () => this.fetchState(),
      onState: (state) => this.onStateUpdate?.(state),
    })
    await this.poller.pollNow()
    this.poller.start()
  }

  private async selectVehicle(client: PorscheClient, wanted: string | undefined): Promise<string> {
    const vins = (await client.listVehicles()).map((v) => asString(v.vin)).filter((v): v is string => v !== null)
    if (wanted) {
      if (vins.includes(wanted)) return wanted
      throw new IntegrationError(ErrorCode.INVALID_CONFIG, 'The configured VIN is not on this Porsche account', {
        recoverable: false,
      })
    }
    if (vins.length === 1) return vins[0]
    throw new IntegrationError(
      ErrorCode.INVALID_CONFIG,
      vins.length === 0
        ? 'No vehicles on this Porsche account'
        : `This Porsche account has ${vins.length} vehicles; set vin in the configuration`,
      { recoverable: false }
    )
  }

  async disconnect(): Promise<void> {
    this.poller?.stop()
    this.poller = null
    this.client = null
    this.vin = null
    this.config = null
  }

  async fetchState(): Promise<IntegrationState> {
    if (!this.client || !this.vin) {
      throw new IntegrationError(ErrorCode.CONNECTION_FAILED, 'Adapter is not connected', { recoverable: true })
    }
    try {
      return mapPorscheOverview(await this.client.getStoredOverview(this.vin))
    } catch (err) {
      throw this.wrapError(err, ErrorCode.NETWORK_ERROR)
    }
  }

  getStatus(): ConnectionStatus {
    return this.poller?.status ?? 'disconnected'
  }

  getLastError(): IntegrationError | null {
    return this.poller?.lastError ?? null
  }
}

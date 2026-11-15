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
import { fetchAllEntities } from './client'
import {
  VIESSMANN_DEFAULT_POLL_INTERVAL_MS,
  VIESSMANN_ENTITIES,
  viessmannConfigSchema,
  type EspHomeEntityResponse,
  type ViessmannConfig,
  type ViessmannEntities,
  type ViessmannState,
} from './types'

const numberValue = (entity: EspHomeEntityResponse | null): number | null =>
  typeof entity?.value === 'number' && Number.isFinite(entity.value) ? entity.value : null

const booleanValue = (entity: EspHomeEntityResponse | null): boolean | null => {
  if (typeof entity?.value === 'boolean') return entity.value
  if (entity?.state === 'ON') return true
  if (entity?.state === 'OFF') return false
  return null
}

const textValue = (entity: EspHomeEntityResponse | null): string | null => {
  const text = typeof entity?.value === 'string' ? entity.value : entity?.state
  return typeof text === 'string' && text !== '' ? text : null
}

export function mapViessmannEntities(raw: ViessmannEntities): ViessmannState {
  const fields = {
    boilerTempC: numberValue(raw.boilerTempC),
    hotWaterTempC: numberValue(raw.hotWaterTempC),
    outsideTempC: numberValue(raw.outsideTempC),
    burnerOn: booleanValue(raw.burnerOn),
    modulationPercent: numberValue(raw.modulationPercent),
    burnerHours: numberValue(raw.burnerHours),
    burnerStarts: numberValue(raw.burnerStarts),
    operatingMode: textValue(raw.operatingMode),
    flowTempC: numberValue(raw.flowTempC),
    pumpOn: booleanValue(raw.pumpOn),
  }
  const unavailableFields = Object.entries(fields)
    .filter(([, value]) => value === null)
    .map(([name]) => name)

  return {
    online: true,
    lastUpdated: new Date(),
    ...fields,
    hardwareVerified: false,
    unavailableFields,
  }
}

const EXPECTED_ENTITY_LIST = Object.values(VIESSMANN_ENTITIES)
  .map(({ domain, name }) => `${domain}/${name}`)
  .join(', ')

export class ViessmannAdapter extends BaseAdapter<ViessmannConfig> {
  readonly id = 'viessmann'
  readonly name = 'Viessmann Heating (Optolink)'
  readonly description =
    'Viessmann Vitotronic boiler via an ESP32 Optolink bridge running ESPHome web_server (read-only, untested against hardware)'
  readonly category: AdapterCategory = 'heating'
  readonly configSchema = viessmannConfigSchema as unknown as z.ZodObject<z.ZodRawShape>

  readonly capabilities: AdapterCapabilities = {
    canFetchState: true,
    canSendCommands: false,
    canSubscribe: false,
    pollInterval: VIESSMANN_DEFAULT_POLL_INTERVAL_MS,
  }

  private poller: Poller | null = null
  private inFlight: Promise<IntegrationState> | null = null

  async connect(config: ViessmannConfig): Promise<void> {
    const validated = this.validateConfig(config)
    this.config = validated

    let first: IntegrationState
    try {
      first = await this.fetchState()
    } catch (err) {
      this.config = null
      if (err instanceof IntegrationError && err.code === ErrorCode.CONNECTION_FAILED) throw err
      throw new IntegrationError(ErrorCode.CONNECTION_FAILED, 'Could not reach the Optolink bridge', {
        recoverable: true,
        cause: err,
      })
    }

    this.poller = createPoller({
      intervalMs: validated.pollIntervalMs ?? VIESSMANN_DEFAULT_POLL_INTERVAL_MS,
      fetch: () => this.fetchState(),
      onState: (state) => this.onStateUpdate?.(state),
    })
    this.onStateUpdate?.(first)
    this.poller.start()
  }

  async disconnect(): Promise<void> {
    this.poller?.stop()
    this.poller = null
    this.config = null
  }

  // A slow bridge can take longer than the poll interval; overlapping reads would defeat the sequential requests.
  async fetchState(): Promise<IntegrationState> {
    if (!this.inFlight) {
      this.inFlight = this.readState().finally(() => {
        this.inFlight = null
      })
    }
    return this.inFlight
  }

  private async readState(): Promise<IntegrationState> {
    const cfg = this.config
    if (!cfg) {
      throw new IntegrationError(ErrorCode.CONNECTION_FAILED, 'Adapter is not connected', {
        recoverable: true,
      })
    }
    let raw: ViessmannEntities
    try {
      raw = await fetchAllEntities(cfg.host)
    } catch (err) {
      throw this.wrapError(err, ErrorCode.NETWORK_ERROR)
    }
    // A device that answers but knows none of the names is a different firmware or a YAML mismatch, not a cold boiler.
    if (Object.values(raw).every((entity) => entity === null)) {
      throw new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        `The device exposes none of the expected ESPHome entities (${EXPECTED_ENTITY_LIST})`,
        { recoverable: false }
      )
    }
    return mapViessmannEntities(raw)
  }

  getStatus(): ConnectionStatus {
    return this.poller?.status ?? 'disconnected'
  }

  getLastError(): IntegrationError | null {
    return this.poller?.lastError ?? null
  }
}

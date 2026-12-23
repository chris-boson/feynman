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
import { fetchMyPvData, fetchMyPvDeviceInfo } from './client'
import {
  MYPV_DEFAULT_POLL_INTERVAL_MS,
  myPvConfigSchema,
  type MyPvConfig,
  type MyPvData,
  type MyPvState,
} from './types'

const SUPPORTED_DEVICE_PREFIXES = ['AC ELWA', 'AC THOR']

const asNumber = (value: unknown): number | null =>
  typeof value === 'number' && Number.isFinite(value) ? value : null

const asString = (value: unknown): string | null =>
  typeof value === 'string' && value !== 'null' ? value : null

const asFlag = (value: unknown): boolean | null => {
  const n = asNumber(value)
  return n === null ? null : n !== 0
}

// Assumed tenths of °C (595 → 59.5 °C); unverified against the device display, hence tempScaleVerified: false.
const tenths = (value: unknown): number | null => {
  const n = asNumber(value)
  return n === null ? null : n / 10
}

export function mapMyPvData(raw: MyPvData): MyPvState {
  const fields = {
    powerW: asNumber(raw.power),
    boostPowerW: asNumber(raw.boostpower),
    waterTempC: tenths(raw.temp1),
    targetTempC: tenths(raw.ww1target),
    boostActive: asFlag(raw.boostactive),
    blockActive: asFlag(raw.blockactive),
    statusCode: asNumber(raw.status),
    controlState: asString(raw.ctrlstate),
    surplusW: asNumber(raw.surplus),
    deviceModel: asString(raw.device),
    firmware: asString(raw.fwversion),
  }
  const unavailableFields = Object.entries(fields)
    .filter(([, value]) => value === null)
    .map(([name]) => name)

  return {
    online: true,
    lastUpdated: new Date(),
    ...fields,
    tempScaleVerified: false,
    unavailableFields,
  }
}

export class MyPvAdapter extends BaseAdapter<MyPvConfig> {
  readonly id = 'mypv'
  readonly name = 'my-PV Heating Rod'
  readonly description = 'my-PV AC ELWA / AC THOR heating rod via its local JSON interface (read-only)'
  readonly category: AdapterCategory = 'heating'
  readonly configSchema = myPvConfigSchema as unknown as z.ZodObject<z.ZodRawShape>

  readonly capabilities: AdapterCapabilities = {
    canFetchState: true,
    canSendCommands: false,
    canSubscribe: false,
    pollInterval: MYPV_DEFAULT_POLL_INTERVAL_MS,
  }

  private poller: Poller | null = null

  async connect(config: MyPvConfig): Promise<void> {
    const validated = this.validateConfig(config)

    let device: string | null
    try {
      device = asString((await fetchMyPvDeviceInfo(validated.host)).device)
    } catch (err) {
      throw new IntegrationError(ErrorCode.CONNECTION_FAILED, 'Could not reach the heating rod', {
        recoverable: true,
        cause: err,
      })
    }
    if (!device || !SUPPORTED_DEVICE_PREFIXES.some((prefix) => device.startsWith(prefix))) {
      throw new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        `Unsupported device "${device ?? 'unknown'}": expected an AC ELWA or AC THOR`,
        { recoverable: false }
      )
    }

    this.config = validated
    this.poller = createPoller({
      intervalMs: validated.pollIntervalMs ?? MYPV_DEFAULT_POLL_INTERVAL_MS,
      fetch: () => this.fetchState(),
      onState: (state) => this.onStateUpdate?.(state),
    })
    await this.poller.pollNow()
    this.poller.start()
  }

  async disconnect(): Promise<void> {
    this.poller?.stop()
    this.poller = null
    this.config = null
  }

  async fetchState(): Promise<IntegrationState> {
    const cfg = this.config
    if (!cfg) {
      throw new IntegrationError(ErrorCode.CONNECTION_FAILED, 'Adapter is not connected', {
        recoverable: true,
      })
    }
    try {
      return mapMyPvData(await fetchMyPvData(cfg.host))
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

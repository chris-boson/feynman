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
import { kostalConfigSchema, type KostalConfig, type KostalState } from './types'
import { createKostalSession } from './auth'
import { fetchProcessData, type ProcessDataResponse } from './client'

const PROCESSDATA_MODULES = [
  {
    moduleid: 'devices:local',
    // HomePv_P + PV2Bat_P = total AC solar output (Dc_P is DC bus and includes battery discharge)
    processdataids: ['HomePv_P', 'PV2Bat_P', 'Grid_P', 'Home_P'],
  },
  {
    moduleid: 'devices:local:battery',
    processdataids: ['SoC', 'P'],
  },
]

export class KostalAdapter extends BaseAdapter<KostalConfig> {
  readonly id = 'kostal'
  readonly name = 'Kostal Solar Inverter'
  readonly description = 'Kostal PLENTICORE solar inverter integration via local REST API'
  readonly category: AdapterCategory = 'solar'
  readonly configSchema = kostalConfigSchema as unknown as z.ZodObject<z.ZodRawShape>

  readonly capabilities: AdapterCapabilities = {
    canFetchState: true,
    canSendCommands: false,
    canSubscribe: false,
    pollInterval: 5000,
  }

  private sessionId: string | null = null
  private pollingTimer: ReturnType<typeof setInterval> | null = null
  private consecutiveFailures = 0
  private lastErrorValue: IntegrationError | null = null
  private status: ConnectionStatus = 'disconnected'
  onStateUpdate: ((state: IntegrationState) => void) | null = null

  get diagnosticThreshold(): number {
    const interval = (this.config as KostalConfig | null)?.pollIntervalMs ?? 5000
    return Math.ceil(60000 / interval)
  }

  async connect(config: KostalConfig): Promise<void> {
    const validated = this.validateConfig(config)
    this.config = validated

    try {
      this.sessionId = await createKostalSession(validated.host, validated.password ?? '')
    } catch (err) {
      this.config = null
      throw this.wrapError(err, ErrorCode.CONNECTION_FAILED)
    }

    this.status = 'connected'
    this.consecutiveFailures = 0
    this.lastErrorValue = null

    // FR-011: immediate first poll
    await this._poll()

    const interval = validated.pollIntervalMs ?? 5000
    this.pollingTimer = setInterval(() => {
      this._poll().catch(() => {})
    }, interval)
  }

  async disconnect(): Promise<void> {
    try {
      if (this.pollingTimer !== null) {
        clearInterval(this.pollingTimer)
        this.pollingTimer = null
      }
      this.sessionId = null
      this.config = null
      this.status = 'disconnected'
    } catch (err) {
      this.log('error', 'Error during disconnect cleanup', { err: String(err) })
    }
  }

  async fetchState(): Promise<IntegrationState> {
    const cfg = this.config as KostalConfig
    if (!cfg || !this.sessionId) {
      throw new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        'Adapter is not connected',
        { recoverable: true }
      )
    }

    let raw: ProcessDataResponse[]
    try {
      raw = await fetchProcessData(cfg.host, this.sessionId, PROCESSDATA_MODULES)
    } catch (err) {
      if (err instanceof IntegrationError && err.code === ErrorCode.UNAUTHORIZED) {
        // Re-authenticate once
        try {
          this.sessionId = await createKostalSession(cfg.host, cfg.password ?? '')
        } catch (authErr) {
          throw new IntegrationError(
            ErrorCode.UNAUTHORIZED,
            'Re-authentication failed',
            { recoverable: true, cause: authErr }
          )
        }
        // Retry fetch once after re-auth
        try {
          raw = await fetchProcessData(cfg.host, this.sessionId, PROCESSDATA_MODULES)
        } catch (retryErr) {
          throw new IntegrationError(
            ErrorCode.UNAUTHORIZED,
            'Fetch failed after re-authentication',
            { recoverable: true, cause: retryErr }
          )
        }
      } else {
        throw this.wrapError(err, ErrorCode.NETWORK_ERROR)
      }
    }

    return this._mapState(raw)
  }

  private _mapState(raw: ProcessDataResponse[]): KostalState {
    const localModule = raw.find((m) => m.moduleid === 'devices:local')
    const batteryModule = raw.find((m) => m.moduleid === 'devices:local:battery')

    const getField = (module: ProcessDataResponse | undefined, id: string): number | null => {
      if (!module) return null
      const field = module.processdata.find((f) => f.id === id)
      return field !== undefined ? field.value : null
    }

    // True solar output = power to home from PV + power from PV to battery
    const homePvW = getField(localModule, 'HomePv_P')
    const pv2BatW = getField(localModule, 'PV2Bat_P')
    const solarProductionW =
      homePvW !== null || pv2BatW !== null
        ? (homePvW ?? 0) + (pv2BatW ?? 0)
        : null
    const homeConsumptionW = getField(localModule, 'Home_P')
    const gridPowerW = getField(localModule, 'Grid_P')

    const hasBatteryModule =
      batteryModule !== undefined && batteryModule.processdata.length > 0
    const batterySoC = hasBatteryModule ? getField(batteryModule, 'SoC') : null
    const batteryPowerW = hasBatteryModule ? getField(batteryModule, 'P') : null
    const batteryInstalled = hasBatteryModule

    const unavailableFields: string[] = []
    if (solarProductionW === null) unavailableFields.push('solarProductionW')
    if (homeConsumptionW === null) unavailableFields.push('homeConsumptionW')
    if (gridPowerW === null) unavailableFields.push('gridPowerW')
    if (!batteryInstalled) {
      unavailableFields.push('batterySoC', 'batteryPowerW')
    }

    return {
      online: true,
      lastUpdated: new Date(),
      solarProductionW,
      homeConsumptionW,
      gridPowerW,
      batterySoC,
      batteryPowerW,
      batteryInstalled,
      unavailableFields,
    }
  }

  private async _poll(): Promise<void> {
    try {
      const state = await this.fetchState()
      this.consecutiveFailures = 0
      this.lastErrorValue = null
      this.status = 'connected'
      this.onStateUpdate?.(state)
    } catch (err) {
      this.consecutiveFailures++
      this.status = 'error'
      if (this.consecutiveFailures >= this.diagnosticThreshold) {
        this.lastErrorValue =
          err instanceof IntegrationError
            ? err
            : new IntegrationError(ErrorCode.NETWORK_ERROR, String(err), { recoverable: true })
      }
    }
  }

  // Test-observable accessors
  getStatus(): ConnectionStatus {
    return this.status
  }

  getConsecutiveFailures(): number {
    return this.consecutiveFailures
  }

  getLastError(): IntegrationError | null {
    return this.lastErrorValue
  }
}

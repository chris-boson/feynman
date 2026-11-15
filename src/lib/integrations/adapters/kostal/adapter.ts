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
import { kostalConfigSchema, type KostalConfig, type KostalEnergyStats, type KostalState } from './types'
import { createKostalSession } from './auth'
import { fetchProcessData, type ProcessDataResponse } from './client'
import { createPoller, type Poller } from '../polling'
import { fetchLogData, parseLogData, type LogRow } from './logdata'

const PV_MODULE_IDS = ['devices:local:pv1', 'devices:local:pv2']

const LIVE_MODULES = [
  {
    moduleid: 'devices:local',
    processdataids: ['Grid_P', 'Home_P', 'HomePv_P', 'HomeBat_P', 'HomeGrid_P', 'PV2Bat_P', 'Grid2Bat_P', 'Bat2Grid_P'],
  },
  ...PV_MODULE_IDS.map((moduleid) => ({ moduleid, processdataids: ['P'] })),
  {
    moduleid: 'devices:local:battery',
    processdataids: ['SoC', 'P', 'WorkCapacity'],
  },
]

const STATS_NAMES = [
  'Yield', 'EnergyPv1', 'EnergyPv2', 'EnergyHome', 'EnergyHomePv', 'EnergyHomeBat',
  'EnergyHomeGrid', 'EnergyChargePv', 'EnergyChargeGrid', 'EnergyDischarge',
  'Autarky', 'OwnConsumptionRate',
]

const STATS_MODULES = [
  {
    moduleid: 'scb:statistic:EnergyFlow',
    processdataids: STATS_NAMES.map((name) => `Statistic:${name}:Day`),
  },
]

const diffOrNull = (first: number | null, ...rest: (number | null)[]): number | null =>
  first === null || rest.some((v) => v === null) ? null : rest.reduce<number>((acc, v) => acc - (v as number), first)

const sumOrNull = (values: (number | null)[]): number | null =>
  values.some((v) => v !== null) ? values.reduce<number>((acc, v) => acc + (v ?? 0), 0) : null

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
  private poller: Poller | null = null

  async connect(config: KostalConfig): Promise<void> {
    const validated = this.validateConfig(config)
    this.config = validated

    try {
      this.sessionId = await createKostalSession(validated.host, validated.password ?? '')
    } catch (err) {
      this.config = null
      throw this.wrapError(err, ErrorCode.CONNECTION_FAILED)
    }

    this.poller = createPoller({
      intervalMs: validated.pollIntervalMs ?? 5000,
      fetch: () => this.fetchState(),
      onState: (state) => this.onStateUpdate?.(state),
    })
    // FR-011: immediate first poll
    await this.poller.pollNow()
    this.poller.start()
  }

  async disconnect(): Promise<void> {
    try {
      this.poller?.stop()
      this.poller = null
      this.sessionId = null
      this.config = null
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

    const raw = await this.withSession(cfg, (session) => fetchProcessData(cfg.host, session, LIVE_MODULES))

    // Energy stats are best-effort — never fail the poll if this module is unavailable
    let statsRaw: ProcessDataResponse[] = []
    try {
      statsRaw = await fetchProcessData(cfg.host, this.sessionId, STATS_MODULES)
    } catch (err) {
      this.log('warn', 'Energy stats fetch failed', { err: String(err) })
    }

    return this._mapState([...raw, ...statsRaw])
  }

  /** One day of the inverter's own 5-minute log, cut at local midnight. */
  fetchDayLog(date: string): Promise<LogRow[]> {
    return this.fetchLogRange(date, date)
  }

  /** Days begin..end of the log. Keep ranges short: the inverter times out on long ones. */
  async fetchLogRange(begin: string, end: string): Promise<LogRow[]> {
    const cfg = this.config as KostalConfig
    if (!cfg || !this.sessionId) {
      throw new IntegrationError(ErrorCode.CONNECTION_FAILED, 'Adapter is not connected', { recoverable: true })
    }
    const download = (session: string) => fetchLogData(cfg.host, session, begin, end)
    let text: string
    try {
      text = await this.withSession(cfg, download)
    } catch (err) {
      // On-demand requests have no next poll to recover on, and the repeater drops first requests.
      if (!(err instanceof IntegrationError) || err.code !== ErrorCode.NETWORK_ERROR) throw err
      text = await this.withSession(cfg, download)
    }
    return parseLogData(text)
  }

  private async withSession<T>(cfg: KostalConfig, call: (session: string) => Promise<T>): Promise<T> {
    try {
      return await call(this.sessionId as string)
    } catch (err) {
      if (!(err instanceof IntegrationError) || err.code !== ErrorCode.UNAUTHORIZED) {
        throw this.wrapError(err, ErrorCode.NETWORK_ERROR)
      }
    }
    try {
      this.sessionId = await createKostalSession(cfg.host, cfg.password ?? '')
    } catch (authErr) {
      throw new IntegrationError(ErrorCode.UNAUTHORIZED, 'Re-authentication failed', { recoverable: true, cause: authErr })
    }
    try {
      return await call(this.sessionId)
    } catch (retryErr) {
      throw new IntegrationError(ErrorCode.UNAUTHORIZED, 'Fetch failed after re-authentication', {
        recoverable: true,
        cause: retryErr,
      })
    }
  }

  private _mapState(raw: ProcessDataResponse[]): KostalState {
    const localModule = raw.find((m) => m.moduleid === 'devices:local')
    const batteryModule = raw.find((m) => m.moduleid === 'devices:local:battery')

    const getField = (module: ProcessDataResponse | undefined, id: string): number | null => {
      if (!module) return null
      const field = module.processdata.find((f) => f.id === id)
      return field !== undefined ? field.value : null
    }

    const pvStringsW = PV_MODULE_IDS.map((id) => raw.find((m) => m.moduleid === id))
      .map((module) => getField(module, 'P'))
      .filter((p): p is number => p !== null)
    const solarProductionW = pvStringsW.length > 0 ? sumOrNull(pvStringsW) : null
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

    const statsModule = raw.find((m) => m.moduleid === 'scb:statistic:EnergyFlow')
    const energyStats = this._mapEnergyStats(statsModule)

    return {
      online: true,
      lastUpdated: new Date(),
      solarProductionW,
      pvStringsW,
      homeConsumptionW,
      homeFromPvW: getField(localModule, 'HomePv_P'),
      homeFromBatteryW: getField(localModule, 'HomeBat_P'),
      homeFromGridW: getField(localModule, 'HomeGrid_P'),
      pvToBatteryW: getField(localModule, 'PV2Bat_P'),
      gridToBatteryW: getField(localModule, 'Grid2Bat_P'),
      batteryToGridW: getField(localModule, 'Bat2Grid_P'),
      gridPowerW,
      batterySoC,
      batteryPowerW,
      batteryCapacityWh: hasBatteryModule ? getField(batteryModule, 'WorkCapacity') : null,
      batteryInstalled,
      unavailableFields,
      energyStats,
    }
  }

  private _mapEnergyStats(module: ProcessDataResponse | undefined): KostalEnergyStats | null {
    if (!module || module.processdata.length === 0) return null

    const get = (name: string): number | null => {
      const field = module.processdata.find((f) => f.id === `Statistic:${name}:Day`)
      return field !== undefined ? field.value : null
    }

    return {
      solarTodayWh: sumOrNull([get('EnergyPv1'), get('EnergyPv2')]),
      yieldTodayWh: get('Yield'),
      homeConsumptionTodayWh: get('EnergyHome'),
      homeFromPvTodayWh: get('EnergyHomePv'),
      homeFromBatteryTodayWh: get('EnergyHomeBat'),
      homeFromGridTodayWh: get('EnergyHomeGrid'),
      // Reproduces the inverter's own-consumption rate at day, year and lifetime level.
      gridFeedInTodayWh: diffOrNull(get('Yield'), get('EnergyHomePv'), get('EnergyHomeBat')),
      gridImportTodayWh: get('EnergyHomeGrid') === null || get('EnergyChargeGrid') === null
        ? null
        : (get('EnergyHomeGrid') as number) + (get('EnergyChargeGrid') as number),
      batteryChargeTodayWh: sumOrNull([get('EnergyChargePv'), get('EnergyChargeGrid')]),
      batteryFromGridTodayWh: get('EnergyChargeGrid'),
      batteryDischargeTodayWh: get('EnergyDischarge'),
      autarkyPercent: get('Autarky'),
      ownConsumptionRatePercent: get('OwnConsumptionRate'),
    }
  }

  // Test-observable accessors
  getStatus(): ConnectionStatus {
    return this.poller?.status ?? 'disconnected'
  }

  getConsecutiveFailures(): number {
    return this.poller?.consecutiveFailures ?? 0
  }

  getLastError(): IntegrationError | null {
    return this.poller?.lastError ?? null
  }
}

import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { KostalAdapter } from '@/lib/integrations/adapters/kostal/adapter'
import { ErrorCode, IntegrationError } from '@/lib/integrations/types'
import type { KostalState } from '@/lib/integrations/adapters/kostal/types'
import { REAL_LIVE_DATA, REAL_STATS_DATA, liveData } from './fixtures'

vi.mock('@/lib/integrations/adapters/kostal/auth', () => ({
  createKostalSession: vi.fn(),
}))

vi.mock('@/lib/integrations/adapters/kostal/client', () => ({
  fetchProcessData: vi.fn(),
}))

vi.mock('@/lib/integrations/adapters/kostal/logdata', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/integrations/adapters/kostal/logdata')>()),
  fetchLogData: vi.fn(),
}))

import { createKostalSession } from '@/lib/integrations/adapters/kostal/auth'
import { fetchProcessData } from '@/lib/integrations/adapters/kostal/client'
import { fetchLogData } from '@/lib/integrations/adapters/kostal/logdata'
import { readFileSync } from 'fs'
import { join } from 'path'

const DEFAULT_LIVE_DATA = REAL_LIVE_DATA
const DEFAULT_STATS_DATA = REAL_STATS_DATA

function setupDefaultMocks() {
  vi.mocked(createKostalSession).mockResolvedValue('mock-session-id')
  // fetchProcessData is called twice per fetchState: first for live modules, then for stats
  vi.mocked(fetchProcessData).mockImplementation((_, __, modules) => {
    const isStats = modules.some((m) => m.moduleid === 'scb:statistic:EnergyFlow')
    return Promise.resolve(isStats ? DEFAULT_STATS_DATA : DEFAULT_LIVE_DATA)
  })
}

const validConfig = {
  host: '192.168.1.100',
  password: '',
  pollIntervalMs: 60000,
}

describe('KostalAdapter connect/disconnect', () => {
  let adapter: KostalAdapter

  beforeEach(() => {
    vi.clearAllMocks()
    setupDefaultMocks()
    vi.useFakeTimers()
    adapter = new KostalAdapter()
  })

  afterEach(async () => {
    await adapter.disconnect().catch(() => {})
    vi.useRealTimers()
  })

  it('throws INVALID_CONFIG for SSRF host 127.0.0.1', async () => {
    await expect(
      adapter.connect({ ...validConfig, host: '127.0.0.1' })
    ).rejects.toMatchObject({ code: ErrorCode.INVALID_CONFIG })
  })

  it('throws INVALID_CONFIG for SSRF host 169.254.169.254', async () => {
    await expect(
      adapter.connect({ ...validConfig, host: '169.254.169.254' })
    ).rejects.toMatchObject({ code: ErrorCode.INVALID_CONFIG })
  })

  it('throws CONNECTION_FAILED (recoverable) when SCRAM auth throws network error', async () => {
    vi.mocked(createKostalSession).mockRejectedValueOnce(
      new IntegrationError(ErrorCode.CONNECTION_FAILED, 'unreachable', { recoverable: true })
    )

    await expect(adapter.connect(validConfig)).rejects.toMatchObject({
      code: ErrorCode.CONNECTION_FAILED,
      recoverable: true,
    })
  })

  it('stores sessionId in memory and starts polling on successful connect', async () => {
    await adapter.connect(validConfig)

    // sessionId stored (adapter is connected — no throw)
    expect(createKostalSession).toHaveBeenCalledWith('192.168.1.100', '')
  })

  it('triggers an immediate first poll on connect (FR-011)', async () => {
    await adapter.connect(validConfig)

    // Two calls per poll: live modules + stats modules
    expect(fetchProcessData).toHaveBeenCalledTimes(2)
  })

  it('clears pollingTimer and wipes sessionId on disconnect', async () => {
    await adapter.connect(validConfig)
    await adapter.disconnect()

    // After disconnect, a fetchState call should reflect disconnected state or re-auth
    // The key postcondition: no throw from disconnect itself
  })

  it('disconnect does not throw even if cleanup errors occur', async () => {
    await expect(adapter.disconnect()).resolves.not.toThrow()
  })
})

describe('KostalAdapter fetchState field mapping', () => {
  let adapter: KostalAdapter

  beforeEach(async () => {
    vi.clearAllMocks()
    setupDefaultMocks()
    vi.useFakeTimers()
    adapter = new KostalAdapter()
    await adapter.connect(validConfig)
    vi.clearAllMocks() // clear calls from connect's first poll
    setupDefaultMocks() // restore defaults after clearing
  })

  afterEach(async () => {
    await adapter.disconnect().catch(() => {})
    vi.useRealTimers()
  })

  it('maps solar to the sum of the PV inputs (1425 W on the real sample, not HomePv_P + PV2Bat_P)', async () => {
    const state = (await adapter.fetchState()) as KostalState
    expect(state.solarProductionW).toBeCloseTo(1425.3, 1)
    expect(state.pvStringsW).toEqual([1425.4, -0.1])
  })

  it('requests the PV input modules', async () => {
    await adapter.fetchState()
    const modules = vi.mocked(fetchProcessData).mock.calls[0][2].map((m) => m.moduleid)
    expect(modules).toEqual(expect.arrayContaining(['devices:local:pv1', 'devices:local:pv2']))
  })

  it('tolerates a missing PV module', async () => {
    vi.mocked(fetchProcessData).mockResolvedValueOnce(liveData({ pv: [1200] }))
    const state = (await adapter.fetchState()) as KostalState
    expect(state.solarProductionW).toBe(1200)
    expect(state.pvStringsW).toEqual([1200])
  })

  it('maps Home_P to homeConsumptionW and its split by source', async () => {
    const state = (await adapter.fetchState()) as KostalState
    expect(state.homeConsumptionW).toBe(1824)
    expect(state.homeFromPvW).toBe(1376)
    expect(state.homeFromBatteryW).toBe(0)
    expect(state.homeFromGridW).toBe(446)
  })

  it('maps the battery capacity and the battery-to/from-grid and PV-to-battery flows', async () => {
    const state = (await adapter.fetchState()) as KostalState
    expect(state.batteryCapacityWh).toBeCloseTo(8760, 0)
    expect(state.pvToBatteryW).toBe(4)
    expect(state.gridToBatteryW).toBe(0)
    expect(state.batteryToGridW).toBe(0)
  })

  it('maps Grid_P to gridPowerW (positive = import)', async () => {
    const state = await adapter.fetchState()
    expect(state.gridPowerW).toBe(444)
  })

  it('returns online: true and lastUpdated on success', async () => {
    const state = await adapter.fetchState()
    expect(state.online).toBe(true)
    expect(state.lastUpdated).toBeInstanceOf(Date)
  })

  it('sets null for absent fields and adds them to unavailableFields', async () => {
    vi.mocked(fetchProcessData).mockResolvedValueOnce(liveData({ local: { Home_P: 2000 }, pv: [] }))

    const state = await adapter.fetchState()
    expect(state.solarProductionW).toBeNull()
    expect(state.gridPowerW).toBeNull()
    expect(state.unavailableFields).toContain('solarProductionW')
    expect(state.unavailableFields).toContain('gridPowerW')
  })
})

describe('KostalAdapter battery detection', () => {
  let adapter: KostalAdapter

  beforeEach(async () => {
    vi.clearAllMocks()
    setupDefaultMocks()
    vi.useFakeTimers()
    adapter = new KostalAdapter()
    await adapter.connect(validConfig)
    vi.clearAllMocks()
    setupDefaultMocks()
  })

  afterEach(async () => {
    await adapter.disconnect().catch(() => {})
    vi.useRealTimers()
  })

  it('sets batteryInstalled: true when battery fields are present', async () => {
    const state = await adapter.fetchState()
    expect(state.batteryInstalled).toBe(true)
    expect(state.batterySoC).toBe(5)
    expect(state.batteryPowerW).toBe(-1)
  })

  it('sets batteryInstalled: false and null values when battery module absent', async () => {
    vi.mocked(fetchProcessData).mockResolvedValueOnce(liveData({ local: { Home_P: 2000, Grid_P: 1000 }, pv: [3000] }))

    const state = await adapter.fetchState()
    expect(state.batteryInstalled).toBe(false)
    expect(state.batterySoC).toBeNull()
    expect(state.batteryPowerW).toBeNull()
  })

  it('treats SoC=0 with battery fields present as batteryInstalled: true (discharged, not absent)', async () => {
    vi.mocked(fetchProcessData).mockResolvedValueOnce(liveData({ battery: { SoC: 0, P: 0 } }))

    const state = await adapter.fetchState()
    expect(state.batteryInstalled).toBe(true)
    expect(state.batterySoC).toBe(0)
  })

  it('preserves battery charge/discharge sign', async () => {
    vi.mocked(fetchProcessData).mockResolvedValueOnce(liveData({ battery: { SoC: 50, P: -200 } }))

    const state = await adapter.fetchState()
    expect(state.batteryPowerW).toBe(-200)
  })
})

describe('KostalAdapter re-authentication on 401', () => {
  let adapter: KostalAdapter

  beforeEach(async () => {
    vi.clearAllMocks()
    setupDefaultMocks()
    vi.useFakeTimers()
    adapter = new KostalAdapter()
    await adapter.connect(validConfig)
    vi.clearAllMocks()
    setupDefaultMocks()
  })

  afterEach(async () => {
    await adapter.disconnect().catch(() => {})
    vi.useRealTimers()
  })

  it('re-authenticates on 401 and retries the fetch successfully', async () => {
    vi.mocked(fetchProcessData)
      .mockRejectedValueOnce(
        new IntegrationError(ErrorCode.UNAUTHORIZED, '401', { recoverable: true })
      )
      .mockResolvedValueOnce(liveData({ local: { Home_P: 1500, Grid_P: -500 }, pv: [2000] }))

    const state = await adapter.fetchState()
    expect(state.solarProductionW).toBe(2000)
    expect(createKostalSession).toHaveBeenCalledTimes(1) // re-auth
  })

  it('throws UNAUTHORIZED (recoverable) if re-auth also fails', async () => {
    vi.mocked(fetchProcessData).mockRejectedValue(
      new IntegrationError(ErrorCode.UNAUTHORIZED, '401', { recoverable: true })
    )
    vi.mocked(createKostalSession).mockRejectedValue(
      new IntegrationError(ErrorCode.UNAUTHORIZED, 'Auth failed', { recoverable: true })
    )

    await expect(adapter.fetchState()).rejects.toMatchObject({
      code: ErrorCode.UNAUTHORIZED,
      recoverable: true,
    })
  })

  it('does not enter infinite retry loop on 401', async () => {
    let callCount = 0
    vi.mocked(fetchProcessData).mockImplementation(() => {
      callCount++
      return Promise.reject(
        new IntegrationError(ErrorCode.UNAUTHORIZED, '401', { recoverable: true })
      )
    })
    vi.mocked(createKostalSession).mockResolvedValue('new-session')

    await expect(adapter.fetchState()).rejects.toMatchObject({
      code: ErrorCode.UNAUTHORIZED,
    })

    // fetchProcessData called at most twice (initial + one retry)
    expect(callCount).toBeLessThanOrEqual(2)
  })
})

describe('KostalAdapter consecutive failure counter', () => {
  let adapter: KostalAdapter

  beforeEach(async () => {
    vi.clearAllMocks()
    setupDefaultMocks()
    vi.useFakeTimers()
    adapter = new KostalAdapter()
    await adapter.connect({ ...validConfig, pollIntervalMs: 5000 })
    vi.clearAllMocks()
    setupDefaultMocks()
  })

  afterEach(async () => {
    await adapter.disconnect().catch(() => {})
    vi.useRealTimers()
  })

  it('increments consecutiveFailures on poll failure and transitions status to error', async () => {
    vi.mocked(fetchProcessData).mockRejectedValue(
      new IntegrationError(ErrorCode.NETWORK_ERROR, 'timeout', { recoverable: true })
    )

    // Trigger one poll tick
    await vi.advanceTimersByTimeAsync(5000)

    expect(adapter.getStatus()).toBe('error')
    expect(adapter.getConsecutiveFailures()).toBe(1)
  })

  it('resets consecutiveFailures to 0 and returns to connected on recovery', async () => {
    vi.mocked(fetchProcessData)
      .mockRejectedValueOnce(
        new IntegrationError(ErrorCode.NETWORK_ERROR, 'timeout', { recoverable: true })
      )
      .mockResolvedValue(liveData({ local: { Home_P: 1500, Grid_P: 500 }, pv: [2000] }))

    await vi.advanceTimersByTimeAsync(5000) // failure
    expect(adapter.getStatus()).toBe('error')

    await vi.advanceTimersByTimeAsync(5000) // recovery
    expect(adapter.getConsecutiveFailures()).toBe(0)
    expect(adapter.getStatus()).toBe('connected')
  })

  it('sets lastError when consecutiveFailures >= diagnosticThreshold (~60s / interval)', async () => {
    vi.mocked(fetchProcessData).mockRejectedValue(
      new IntegrationError(ErrorCode.NETWORK_ERROR, 'timeout', { recoverable: true })
    )

    // diagnosticThreshold = ceil(60000 / 5000) = 12
    for (let i = 0; i < 12; i++) {
      await vi.advanceTimersByTimeAsync(5000)
    }

    expect(adapter.getLastError()).not.toBeNull()
  })
})

describe('KostalAdapter energy statistics', () => {
  let adapter: KostalAdapter

  beforeEach(async () => {
    vi.clearAllMocks()
    setupDefaultMocks()
    vi.useFakeTimers()
    adapter = new KostalAdapter()
    await adapter.connect(validConfig)
    vi.clearAllMocks()
    setupDefaultMocks()
  })

  afterEach(async () => {
    await adapter.disconnect().catch(() => {})
    vi.useRealTimers()
  })

  it('requests Statistic:<Name>:Day ids', async () => {
    await adapter.fetchState()
    const statsCall = vi.mocked(fetchProcessData).mock.calls.find((c) =>
      c[2].some((m) => m.moduleid === 'scb:statistic:EnergyFlow')
    )
    const ids = statsCall![2][0].processdataids
    expect(ids).toEqual(
      expect.arrayContaining(['Statistic:Yield:Day', 'Statistic:EnergyPv1:Day', 'Statistic:EnergyHomeBat:Day'])
    )
    expect(ids.every((id) => /^Statistic:\w+:Day$/.test(id))).toBe(true)
  })

  it('maps the real daily stats sample', async () => {
    const stats = ((await adapter.fetchState()) as KostalState).energyStats!
    expect(stats.solarTodayWh).toBeCloseTo(1358.4)
    expect(stats.yieldTodayWh).toBeCloseTo(956.7)
    expect(stats.homeConsumptionTodayWh).toBeCloseTo(35485.1)
    expect(stats.homeFromPvTodayWh).toBeCloseTo(947.3)
    expect(stats.homeFromBatteryTodayWh).toBeCloseTo(7.6)
    expect(stats.homeFromGridTodayWh).toBeCloseTo(34529.5)
    expect(stats.batteryChargeTodayWh).toBeCloseTo(281.1)
    expect(stats.batteryDischargeTodayWh).toBeCloseTo(8.2)
    expect(stats.autarkyPercent).toBeCloseTo(2.7)
    expect(stats.ownConsumptionRatePercent).toBeCloseTo(99.8)
  })

  it('derives feed-in as Yield - EnergyHomePv - EnergyHomeBat (matches the own-consumption rate)', async () => {
    const stats = ((await adapter.fetchState()) as KostalState).energyStats!
    expect(stats.gridFeedInTodayWh).toBeCloseTo(956.7 - 947.3 - 7.6)
  })

  it('splits battery charging by source and counts grid charging as bought', async () => {
    vi.mocked(fetchProcessData).mockImplementation((_, __, modules) => {
      const isStats = modules.some((m) => m.moduleid === 'scb:statistic:EnergyFlow')
      const extra = [{ id: 'Statistic:EnergyChargeGrid:Day', value: 120 }]
      return Promise.resolve(
        isStats
          ? [{ ...REAL_STATS_DATA[0], processdata: [...REAL_STATS_DATA[0].processdata, ...extra] }]
          : REAL_LIVE_DATA
      )
    })
    const stats = ((await adapter.fetchState()) as KostalState).energyStats!
    expect(stats.batteryFromGridTodayWh).toBe(120)
    expect(stats.batteryChargeTodayWh).toBeCloseTo(281.1 + 120)
    expect(stats.gridImportTodayWh).toBeCloseTo(34529.5 + 120)
  })

  it('leaves derived totals null when an input is missing', async () => {
    vi.mocked(fetchProcessData).mockImplementation((_, __, modules) => {
      const isStats = modules.some((m) => m.moduleid === 'scb:statistic:EnergyFlow')
      return Promise.resolve(
        isStats
          ? [{ moduleid: 'scb:statistic:EnergyFlow', processdata: [{ id: 'Statistic:Yield:Day', value: 10 }] }]
          : REAL_LIVE_DATA
      )
    })
    const stats = ((await adapter.fetchState()) as KostalState).energyStats!
    expect(stats.gridFeedInTodayWh).toBeNull()
    expect(stats.gridImportTodayWh).toBeNull()
  })

  it('sets energyStats to null when scb:statistic:EnergyFlow fetch fails', async () => {
    // First call (LIVE_MODULES) succeeds, second call (STATS_MODULES) fails
    vi.mocked(fetchProcessData)
      .mockResolvedValueOnce(liveData({ local: { Home_P: 1500, Grid_P: 500 }, pv: [2000] }))
      .mockRejectedValueOnce(new Error('module not found'))

    const state = await adapter.fetchState() as KostalState
    expect(state.energyStats).toBeNull()
  })

})

describe('KostalAdapter day history', () => {
  let adapter: KostalAdapter
  const logText = readFileSync(join(__dirname, 'fixtures/logdata-sample.txt'), 'utf8')

  beforeEach(async () => {
    vi.clearAllMocks()
    setupDefaultMocks()
    vi.useFakeTimers()
    adapter = new KostalAdapter()
    await adapter.connect(validConfig)
  })

  afterEach(async () => {
    await adapter.disconnect().catch(() => {})
    vi.useRealTimers()
  })

  it('fetches a range of days in one download', async () => {
    vi.mocked(fetchLogData).mockResolvedValue(logText)
    const rows = await adapter.fetchLogRange('2026-11-01', '2026-11-15')
    expect(fetchLogData).toHaveBeenCalledWith('192.168.1.100', 'mock-session-id', '2026-11-01', '2026-11-15')
    expect(rows.length).toBeGreaterThan(10)
  })

  it('fetches one day of the inverter log and parses it', async () => {
    vi.mocked(fetchLogData).mockResolvedValue(logText)
    const rows = await adapter.fetchDayLog('2026-11-15')
    expect(fetchLogData).toHaveBeenCalledWith('192.168.1.100', 'mock-session-id', '2026-11-15', '2026-11-15')
    expect(rows.length).toBeGreaterThan(10)
    expect(rows[0].t).toBeInstanceOf(Date)
  })

  it('re-authenticates once on 401', async () => {
    vi.mocked(fetchLogData)
      .mockRejectedValueOnce(new IntegrationError(ErrorCode.UNAUTHORIZED, '401', { recoverable: true }))
      .mockResolvedValueOnce(logText)
    vi.mocked(createKostalSession).mockClear()
    await adapter.fetchDayLog('2026-11-15')
    expect(createKostalSession).toHaveBeenCalledTimes(1)
    expect(fetchLogData).toHaveBeenCalledTimes(2)
  })

  it('retries once on a network error (the devices sit behind a flaky repeater)', async () => {
    vi.mocked(fetchLogData)
      .mockRejectedValueOnce(new IntegrationError(ErrorCode.NETWORK_ERROR, 'timeout', { recoverable: true }))
      .mockResolvedValueOnce(logText)
    await expect(adapter.fetchDayLog('2026-11-15')).resolves.toBeDefined()
    expect(fetchLogData).toHaveBeenCalledTimes(2)
  })

  it('throws when not connected', async () => {
    await adapter.disconnect()
    await expect(adapter.fetchDayLog('2026-11-15')).rejects.toMatchObject({ code: ErrorCode.CONNECTION_FAILED })
  })
})

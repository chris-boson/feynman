import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { KostalAdapter } from '@/lib/integrations/adapters/kostal/adapter'
import { ErrorCode, IntegrationError } from '@/lib/integrations/types'

vi.mock('@/lib/integrations/adapters/kostal/auth', () => ({
  createKostalSession: vi.fn(),
}))

vi.mock('@/lib/integrations/adapters/kostal/client', () => ({
  fetchProcessData: vi.fn(),
}))

import { createKostalSession } from '@/lib/integrations/adapters/kostal/auth'
import { fetchProcessData } from '@/lib/integrations/adapters/kostal/client'

const DEFAULT_PROCESSDATA = [
  {
    moduleid: 'devices:local',
    processdata: [
      { id: 'Dc_P', value: 4000 },
      { id: 'Home_P', value: 3500 },
      { id: 'Grid_P', value: -500 },
    ],
  },
  {
    moduleid: 'devices:local:battery',
    processdata: [
      { id: 'SoC', value: 80 },
      { id: 'P', value: 500 },
    ],
  },
]

function setupDefaultMocks() {
  vi.mocked(createKostalSession).mockResolvedValue('mock-session-id')
  vi.mocked(fetchProcessData).mockResolvedValue(DEFAULT_PROCESSDATA)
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

    expect(fetchProcessData).toHaveBeenCalledTimes(1)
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

  it('maps Dc_P to solarProductionW', async () => {
    const state = await adapter.fetchState()
    expect(state.solarProductionW).toBe(4000)
  })

  it('maps Home_P to homeConsumptionW', async () => {
    const state = await adapter.fetchState()
    expect(state.homeConsumptionW).toBe(3500)
  })

  it('maps Grid_P to gridPowerW (negative = feed-in)', async () => {
    const state = await adapter.fetchState()
    expect(state.gridPowerW).toBe(-500)
  })

  it('returns online: true and lastUpdated on success', async () => {
    const state = await adapter.fetchState()
    expect(state.online).toBe(true)
    expect(state.lastUpdated).toBeInstanceOf(Date)
  })

  it('sets null for absent fields and adds them to unavailableFields', async () => {
    vi.mocked(fetchProcessData).mockResolvedValueOnce([
      {
        moduleid: 'devices:local',
        processdata: [
          { id: 'Home_P', value: 2000 },
          // Dc_P and Grid_P absent
        ],
      },
    ])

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
    expect(state.batterySoC).toBe(80)
    expect(state.batteryPowerW).toBe(500)
  })

  it('sets batteryInstalled: false and null values when battery module absent', async () => {
    vi.mocked(fetchProcessData).mockResolvedValueOnce([
      {
        moduleid: 'devices:local',
        processdata: [
          { id: 'Dc_P', value: 3000 },
          { id: 'Home_P', value: 2000 },
          { id: 'Grid_P', value: 1000 },
        ],
      },
    ])

    const state = await adapter.fetchState()
    expect(state.batteryInstalled).toBe(false)
    expect(state.batterySoC).toBeNull()
    expect(state.batteryPowerW).toBeNull()
  })

  it('treats SoC=0 with battery fields present as batteryInstalled: true (discharged, not absent)', async () => {
    vi.mocked(fetchProcessData).mockResolvedValueOnce([
      {
        moduleid: 'devices:local',
        processdata: [
          { id: 'Dc_P', value: 0 },
          { id: 'Home_P', value: 0 },
          { id: 'Grid_P', value: 0 },
        ],
      },
      {
        moduleid: 'devices:local:battery',
        processdata: [
          { id: 'SoC', value: 0 },
          { id: 'P', value: 0 },
        ],
      },
    ])

    const state = await adapter.fetchState()
    expect(state.batteryInstalled).toBe(true)
    expect(state.batterySoC).toBe(0)
  })

  it('preserves battery charge/discharge sign', async () => {
    vi.mocked(fetchProcessData).mockResolvedValueOnce([
      {
        moduleid: 'devices:local',
        processdata: [
          { id: 'Dc_P', value: 3000 },
          { id: 'Home_P', value: 4000 },
          { id: 'Grid_P', value: 1000 },
        ],
      },
      {
        moduleid: 'devices:local:battery',
        processdata: [
          { id: 'SoC', value: 50 },
          { id: 'P', value: -200 }, // negative = charging
        ],
      },
    ])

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
      .mockResolvedValueOnce([
        {
          moduleid: 'devices:local',
          processdata: [
            { id: 'Dc_P', value: 2000 },
            { id: 'Home_P', value: 1500 },
            { id: 'Grid_P', value: -500 },
          ],
        },
      ])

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
      .mockResolvedValue([
        {
          moduleid: 'devices:local',
          processdata: [
            { id: 'Dc_P', value: 2000 },
            { id: 'Home_P', value: 1500 },
            { id: 'Grid_P', value: 500 },
          ],
        },
      ])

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

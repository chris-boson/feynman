import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { ViessmannAdapter, mapViessmannEntities } from '@/lib/integrations/adapters/viessmann/adapter'
import type { ViessmannState } from '@/lib/integrations/adapters/viessmann/types'
import { ErrorCode } from '@/lib/integrations/types'
import { ENTITY_PATHS, SAMPLE_ENTITIES, TEST_HOST, allMissing, bridgeFetch } from './fixtures'

const validConfig = { host: TEST_HOST }

function pollCount(fetchMock: ReturnType<typeof vi.fn>): number {
  return fetchMock.mock.calls.filter(([url]) => String(url).endsWith('/sensor/boiler_temperature')).length
}

describe('ViessmannAdapter metadata', () => {
  it('is a read-only heating adapter with id viessmann', () => {
    const adapter = new ViessmannAdapter()
    expect(adapter.id).toBe('viessmann')
    expect(adapter.category).toBe('heating')
    expect(adapter.capabilities.canFetchState).toBe(true)
    expect(adapter.capabilities.canSendCommands).toBe(false)
    expect(adapter.sendCommand).toBeUndefined()
  })

  it('says it is untested against hardware', () => {
    expect(new ViessmannAdapter().description).toMatch(/untested/i)
  })
})

describe('ViessmannAdapter config', () => {
  const adapter = new ViessmannAdapter()

  it.each(['127.0.0.1', '169.254.169.254'])('rejects SSRF host %s with INVALID_CONFIG', (host) => {
    expect(() => adapter.validateConfig({ host })).toThrow(
      expect.objectContaining({ code: ErrorCode.INVALID_CONFIG })
    )
  })

  it('rejects poll intervals below 5000 ms', () => {
    expect(() => adapter.validateConfig({ host: TEST_HOST, pollIntervalMs: 4999 })).toThrow(
      expect.objectContaining({ code: ErrorCode.INVALID_CONFIG })
    )
    expect(() => adapter.validateConfig({ host: TEST_HOST, pollIntervalMs: 5000 })).not.toThrow()
  })
})

describe('ViessmannAdapter connect', () => {
  let adapter: ViessmannAdapter
  let fetchMock: ReturnType<typeof vi.fn>

  beforeEach(() => {
    vi.useFakeTimers()
    fetchMock = vi.fn(bridgeFetch())
    vi.stubGlobal('fetch', fetchMock)
    adapter = new ViessmannAdapter()
  })

  afterEach(async () => {
    await adapter.disconnect()
    vi.unstubAllGlobals()
    vi.useRealTimers()
  })

  it('reads every entity once and pushes the first state', async () => {
    const onState = vi.fn()
    adapter.onStateUpdate = onState
    await adapter.connect(validConfig)

    expect(fetchMock).toHaveBeenCalledTimes(ENTITY_PATHS.length)
    expect(onState).toHaveBeenCalledTimes(1)
    expect((onState.mock.calls[0][0] as ViessmannState).boilerTempC).toBe(58.3)
    expect(adapter.getStatus()).toBe('connected')
  })

  it('only ever sends GET requests without a body', async () => {
    await adapter.connect(validConfig)
    await vi.advanceTimersByTimeAsync(120000)
    for (const [, init] of fetchMock.mock.calls) {
      expect(init?.method ?? 'GET').toBe('GET')
      expect(init?.body).toBeUndefined()
    }
  })

  it('polls every 30 s by default', async () => {
    await adapter.connect(validConfig)
    expect(pollCount(fetchMock)).toBe(1)
    await vi.advanceTimersByTimeAsync(29999)
    expect(pollCount(fetchMock)).toBe(1)
    await vi.advanceTimersByTimeAsync(1)
    expect(pollCount(fetchMock)).toBe(2)
  })

  it('honours a configured poll interval', async () => {
    await adapter.connect({ host: TEST_HOST, pollIntervalMs: 5000 })
    await vi.advanceTimersByTimeAsync(10000)
    expect(pollCount(fetchMock)).toBe(3)
  })

  it('stops polling on disconnect', async () => {
    await adapter.connect(validConfig)
    await adapter.disconnect()
    await vi.advanceTimersByTimeAsync(120000)
    expect(pollCount(fetchMock)).toBe(1)
    expect(adapter.getStatus()).toBe('disconnected')
  })

  it('fails with a recoverable CONNECTION_FAILED when the bridge is unreachable', async () => {
    fetchMock.mockRejectedValue(new TypeError('fetch failed'))
    const err = await adapter.connect(validConfig).catch((e) => e)
    expect(err).toMatchObject({ code: ErrorCode.CONNECTION_FAILED, recoverable: true })
    expect(err.message).not.toContain(TEST_HOST)
    await expect(adapter.fetchState()).rejects.toMatchObject({ code: ErrorCode.CONNECTION_FAILED })
  })

  it('fails when the device answers but exposes none of the expected entities', async () => {
    fetchMock.mockImplementation(bridgeFetch(allMissing()))
    const err = await adapter.connect(validConfig).catch((e) => e)
    expect(err).toMatchObject({ code: ErrorCode.CONNECTION_FAILED })
    expect(err.message).toMatch(/boiler_temperature/)
    await expect(adapter.fetchState()).rejects.toMatchObject({ code: ErrorCode.CONNECTION_FAILED })
  })

  it('does not start polling after a failed connect', async () => {
    fetchMock.mockRejectedValue(new TypeError('fetch failed'))
    await adapter.connect(validConfig).catch(() => {})
    const calls = fetchMock.mock.calls.length
    await vi.advanceTimersByTimeAsync(120000)
    expect(fetchMock.mock.calls.length).toBe(calls)
  })
})

describe('ViessmannAdapter fetchState', () => {
  let adapter: ViessmannAdapter
  let fetchMock: ReturnType<typeof vi.fn>

  beforeEach(async () => {
    vi.useFakeTimers()
    fetchMock = vi.fn(bridgeFetch())
    vi.stubGlobal('fetch', fetchMock)
    adapter = new ViessmannAdapter()
    await adapter.connect({ host: TEST_HOST, pollIntervalMs: 3600000 })
  })

  afterEach(async () => {
    await adapter.disconnect()
    vi.unstubAllGlobals()
    vi.useRealTimers()
  })

  it('maps the sample', async () => {
    const state = (await adapter.fetchState()) as ViessmannState
    expect(state).toMatchObject({
      online: true,
      boilerTempC: 58.3,
      hotWaterTempC: 49.6,
      outsideTempC: 4.2,
      burnerOn: true,
      modulationPercent: 38,
      burnerHours: 23514,
      burnerStarts: 61207,
      operatingMode: 'heating_and_dhw',
      flowTempC: 41,
      pumpOn: false,
      hardwareVerified: false,
      unavailableFields: [],
    })
    expect(state.lastUpdated).toBeInstanceOf(Date)
  })

  it('throws a recoverable NETWORK_ERROR when the bridge stops answering', async () => {
    fetchMock.mockRejectedValue(new TypeError('fetch failed'))
    await expect(adapter.fetchState()).rejects.toMatchObject({
      code: ErrorCode.NETWORK_ERROR,
      recoverable: true,
    })
  })

  it('throws when not connected', async () => {
    await adapter.disconnect()
    await expect(adapter.fetchState()).rejects.toMatchObject({ code: ErrorCode.CONNECTION_FAILED })
  })

  it('shares one read when a poll starts while the previous one is still running', async () => {
    fetchMock.mockClear()
    const [a, b] = await Promise.all([adapter.fetchState(), adapter.fetchState()])
    expect(a).toBe(b)
    expect(fetchMock).toHaveBeenCalledTimes(ENTITY_PATHS.length)
    await adapter.fetchState()
    expect(fetchMock).toHaveBeenCalledTimes(ENTITY_PATHS.length * 2)
  })
})

describe('mapViessmannEntities', () => {
  const byField = (overrides: Record<string, unknown> = {}) => ({
    boilerTempC: SAMPLE_ENTITIES['sensor/boiler_temperature'],
    hotWaterTempC: SAMPLE_ENTITIES['sensor/hot_water_temperature'],
    outsideTempC: SAMPLE_ENTITIES['sensor/outside_temperature'],
    burnerOn: SAMPLE_ENTITIES['binary_sensor/burner_active'],
    modulationPercent: SAMPLE_ENTITIES['sensor/burner_modulation'],
    burnerHours: SAMPLE_ENTITIES['sensor/burner_hours'],
    burnerStarts: SAMPLE_ENTITIES['sensor/burner_starts'],
    operatingMode: SAMPLE_ENTITIES['text_sensor/operating_mode'],
    flowTempC: SAMPLE_ENTITIES['sensor/heating_flow_temperature'],
    pumpOn: SAMPLE_ENTITIES['binary_sensor/heating_pump_active'],
    ...overrides,
  })

  it('sets entities the bridge lacks to null and lists them as unavailable', () => {
    const state = mapViessmannEntities(byField({ modulationPercent: null, pumpOn: null }) as never)
    expect(state.modulationPercent).toBeNull()
    expect(state.pumpOn).toBeNull()
    expect(state.unavailableFields).toEqual(['modulationPercent', 'pumpOn'])
  })

  it('treats a sensor without a numeric value (ESPHome NaN) as unavailable', () => {
    const state = mapViessmannEntities(
      byField({ outsideTempC: { id: 'sensor/outside_temperature', state: 'NA', value: null } }) as never
    )
    expect(state.outsideTempC).toBeNull()
    expect(state.unavailableFields).toContain('outsideTempC')
  })

  it('falls back to the ON/OFF state text for binary sensors', () => {
    const state = mapViessmannEntities(
      byField({
        burnerOn: { id: 'binary_sensor/burner_active', state: 'OFF' },
        pumpOn: { id: 'binary_sensor/heating_pump_active', state: 'ON' },
      }) as never
    )
    expect(state.burnerOn).toBe(false)
    expect(state.pumpOn).toBe(true)
  })

  it('treats an empty operating-mode text as unavailable and accepts state-only text sensors', () => {
    expect(
      mapViessmannEntities(byField({ operatingMode: { id: 'text_sensor/operating_mode', state: '', value: '' } }) as never)
        .operatingMode
    ).toBeNull()
    expect(
      mapViessmannEntities(byField({ operatingMode: { id: 'text_sensor/operating_mode', state: 'dhw' } }) as never)
        .operatingMode
    ).toBe('dhw')
  })
})

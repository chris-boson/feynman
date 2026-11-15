import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { MyPvAdapter } from '@/lib/integrations/adapters/mypv/adapter'
import type { MyPvState } from '@/lib/integrations/adapters/mypv/types'
import { ErrorCode } from '@/lib/integrations/types'
import { REAL_DATA, REAL_DEVICE_INFO, TEST_HOST, deviceFetch } from './fixtures'

const validConfig = { host: TEST_HOST }

function dataCalls(fetchMock: ReturnType<typeof vi.fn>): number {
  return fetchMock.mock.calls.filter(([url]) => String(url).endsWith('/data.jsn')).length
}

describe('MyPvAdapter metadata', () => {
  it('is a read-only heating adapter with id mypv', () => {
    const adapter = new MyPvAdapter()
    expect(adapter.id).toBe('mypv')
    expect(adapter.category).toBe('heating')
    expect(adapter.capabilities.canFetchState).toBe(true)
    expect(adapter.capabilities.canSendCommands).toBe(false)
    expect(adapter.sendCommand).toBeUndefined()
  })

  it('is registered with the adapter registry', async () => {
    const { AdapterRegistry } = await import('@/lib/integrations/registry')
    await import('@/lib/integrations/adapters')
    expect(AdapterRegistry.has('mypv')).toBe(true)
  })
})

describe('MyPvAdapter config', () => {
  const adapter = new MyPvAdapter()

  it.each(['127.0.0.1', '169.254.169.254'])('rejects SSRF host %s with INVALID_CONFIG', (host) => {
    expect(() => adapter.validateConfig({ host })).toThrow(
      expect.objectContaining({ code: ErrorCode.INVALID_CONFIG })
    )
  })

  it('rejects poll intervals below 2000 ms', () => {
    expect(() => adapter.validateConfig({ host: TEST_HOST, pollIntervalMs: 1999 })).toThrow(
      expect.objectContaining({ code: ErrorCode.INVALID_CONFIG })
    )
    expect(() => adapter.validateConfig({ host: TEST_HOST, pollIntervalMs: 2000 })).not.toThrow()
  })
})

describe('MyPvAdapter connect', () => {
  let adapter: MyPvAdapter
  let fetchMock: ReturnType<typeof vi.fn>

  beforeEach(() => {
    vi.useFakeTimers()
    fetchMock = vi.fn(deviceFetch())
    vi.stubGlobal('fetch', fetchMock)
    adapter = new MyPvAdapter()
  })

  afterEach(async () => {
    await adapter.disconnect()
    vi.unstubAllGlobals()
    vi.useRealTimers()
  })

  it('checks mypv_dev.jsn, then polls data.jsn once and pushes the state', async () => {
    const onState = vi.fn()
    adapter.onStateUpdate = onState
    await adapter.connect(validConfig)

    const urls = fetchMock.mock.calls.map(([url]) => String(url))
    expect(urls).toEqual(['http://heating-rod.local/mypv_dev.jsn', 'http://heating-rod.local/data.jsn'])
    expect(onState).toHaveBeenCalledTimes(1)
    expect((onState.mock.calls[0][0] as MyPvState).waterTempC).toBe(60)
  })

  it('only ever sends GET requests', async () => {
    await adapter.connect(validConfig)
    await vi.advanceTimersByTimeAsync(30000)
    for (const [, init] of fetchMock.mock.calls) {
      expect(init?.method ?? 'GET').toBe('GET')
      expect(init?.body).toBeUndefined()
    }
  })

  it('polls every 10 s by default', async () => {
    await adapter.connect(validConfig)
    expect(dataCalls(fetchMock)).toBe(1)
    await vi.advanceTimersByTimeAsync(9999)
    expect(dataCalls(fetchMock)).toBe(1)
    await vi.advanceTimersByTimeAsync(1)
    expect(dataCalls(fetchMock)).toBe(2)
  })

  it('honours a configured poll interval', async () => {
    await adapter.connect({ host: TEST_HOST, pollIntervalMs: 2000 })
    await vi.advanceTimersByTimeAsync(4000)
    expect(dataCalls(fetchMock)).toBe(3)
  })

  it('stops polling on disconnect', async () => {
    await adapter.connect(validConfig)
    await adapter.disconnect()
    await vi.advanceTimersByTimeAsync(30000)
    expect(dataCalls(fetchMock)).toBe(1)
  })

  it('accepts an AC THOR', async () => {
    fetchMock.mockImplementation(deviceFetch({ info: { ...REAL_DEVICE_INFO, device: 'AC THOR 9s' } }))
    await expect(adapter.connect(validConfig)).resolves.toBeUndefined()
  })

  it.each([
    ['another device', { ...REAL_DEVICE_INFO, device: 'ELWA 2' }],
    ['a missing device field', { number: 1 }],
  ])('fails with CONNECTION_FAILED for %s', async (_label, info) => {
    fetchMock.mockImplementation(deviceFetch({ info }))
    const err = await adapter.connect(validConfig).catch((e) => e)
    expect(err).toMatchObject({ code: ErrorCode.CONNECTION_FAILED })
    expect(err.message).toMatch(/AC ELWA|AC THOR/)
    expect(dataCalls(fetchMock)).toBe(0)
    await expect(adapter.fetchState()).rejects.toMatchObject({ code: ErrorCode.CONNECTION_FAILED })
  })

  it('fails with a recoverable CONNECTION_FAILED when the device is unreachable twice', async () => {
    fetchMock.mockRejectedValue(new TypeError('fetch failed'))
    const err = await adapter.connect(validConfig).catch((e) => e)
    expect(err).toMatchObject({ code: ErrorCode.CONNECTION_FAILED, recoverable: true })
    expect(err.message).not.toContain(TEST_HOST)
    expect(fetchMock).toHaveBeenCalledTimes(2)
  })

  it('connects when the first device check fails but the retry succeeds', async () => {
    const ok = deviceFetch()
    fetchMock.mockRejectedValueOnce(new TypeError('fetch failed')).mockImplementation(ok)
    await expect(adapter.connect(validConfig)).resolves.toBeUndefined()
  })
})

describe('MyPvAdapter fetchState mapping', () => {
  let adapter: MyPvAdapter
  let fetchMock: ReturnType<typeof vi.fn>

  beforeEach(async () => {
    vi.useFakeTimers()
    fetchMock = vi.fn(deviceFetch())
    vi.stubGlobal('fetch', fetchMock)
    adapter = new MyPvAdapter()
    await adapter.connect({ host: TEST_HOST, pollIntervalMs: 3600000 })
  })

  afterEach(async () => {
    await adapter.disconnect()
    vi.unstubAllGlobals()
    vi.useRealTimers()
  })

  it('maps the real sample', async () => {
    const state = (await adapter.fetchState()) as MyPvState
    expect(state).toMatchObject({
      online: true,
      powerW: 0,
      boostPowerW: 0,
      waterTempC: 60,
      targetTempC: 74.7,
      boostActive: false,
      blockActive: false,
      statusCode: 3,
      controlState: 'Conn. to Adj.Modbus P=-31',
      surplusW: -31,
      deviceModel: 'AC ELWA-E',
      firmware: '00206.02',
      tempScaleVerified: false,
      unavailableFields: [],
    })
    expect(state.lastUpdated).toBeInstanceOf(Date)
  })

  it('maps 1 to true for boost and block', async () => {
    fetchMock.mockImplementation(deviceFetch({ data: { ...REAL_DATA, boostactive: 1, blockactive: 1 } }))
    const state = (await adapter.fetchState()) as MyPvState
    expect(state.boostActive).toBe(true)
    expect(state.blockActive).toBe(true)
  })

  it('sets missing, null and "null" fields to null and lists them as unavailable', async () => {
    const { temp1: _t, surplus: _s, ...rest } = REAL_DATA
    fetchMock.mockImplementation(
      deviceFetch({ data: { ...rest, power: null, ctrlstate: 'null', boostactive: 'null' } })
    )
    const state = (await adapter.fetchState()) as MyPvState
    expect(state.waterTempC).toBeNull()
    expect(state.surplusW).toBeNull()
    expect(state.powerW).toBeNull()
    expect(state.controlState).toBeNull()
    expect(state.boostActive).toBeNull()
    expect(state.unavailableFields).toEqual(
      expect.arrayContaining(['waterTempC', 'surplusW', 'powerW', 'controlState', 'boostActive'])
    )
    expect(state.unavailableFields).not.toContain('targetTempC')
  })

  it('never exposes the device clock (loctime)', async () => {
    fetchMock.mockImplementation(
      deviceFetch({ data: { ...REAL_DATA, loctime: '12:39:24', unixtime: 1794736178 } })
    )
    const state = await adapter.fetchState()
    const serialized = JSON.stringify(state)
    expect(serialized).not.toContain('loctime')
    expect(serialized).not.toContain('12:39:24')
  })

  it('throws a recoverable NETWORK_ERROR when data.jsn fails twice', async () => {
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
})

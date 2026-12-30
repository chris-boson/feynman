// @vitest-environment node
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { PorscheAdapter, mapPorscheOverview } from '@/lib/integrations/adapters/porsche/adapter'
import { porscheCredentialsFromEnv } from '@/lib/integrations/adapters/porsche'
import type { PorscheState } from '@/lib/integrations/adapters/porsche/types'
import { ErrorCode } from '@/lib/integrations/types'
import {
  OTHER_VIN,
  OVERVIEW_DIRECT_CHARGING,
  OVERVIEW_PROFILE_UNPLUGGED,
  PLACEHOLDER_VIN,
  TEST_EMAIL,
  TEST_PASSWORD,
  VEHICLE_LIST,
  fakePorsche,
  noSleep,
  type FakePorscheOptions,
} from './fixtures'

const ENV = { PORSCHE_EMAIL: TEST_EMAIL, PORSCHE_PASSWORD: TEST_PASSWORD }
const MIN = 60_000

function make(opts: FakePorscheOptions = {}, env: Record<string, string | undefined> = ENV) {
  const fake = fakePorsche(opts)
  const adapter = new PorscheAdapter({
    fetch: fake.fetchMock as unknown as typeof fetch,
    sleep: noSleep,
    env,
  })
  const overviewCalls = () => fake.requests.filter((r) => r.url.pathname.startsWith('/app/connect/v1/vehicles/')).length
  return { ...fake, adapter, overviewCalls }
}

describe('PorscheAdapter metadata', () => {
  it('is a read-only vehicle adapter polling every 32 minutes by default', () => {
    const adapter = new PorscheAdapter()
    expect(adapter.id).toBe('porsche')
    expect(adapter.category).toBe('vehicle')
    expect(adapter.capabilities).toMatchObject({
      canFetchState: true,
      canSendCommands: false,
      canSubscribe: false,
    })
    expect(adapter.capabilities.pollInterval).toBe(32 * MIN)
    expect(adapter.sendCommand).toBeUndefined()
  })
})

describe('PorscheAdapter config', () => {
  const adapter = new PorscheAdapter()

  it('accepts an empty config (credentials come from the environment)', () => {
    expect(() => adapter.validateConfig({})).not.toThrow()
  })

  it('rejects poll intervals below 15 minutes', () => {
    expect(() => adapter.validateConfig({ pollIntervalMs: 15 * MIN - 1 })).toThrow(
      expect.objectContaining({ code: ErrorCode.INVALID_CONFIG })
    )
    expect(() => adapter.validateConfig({ pollIntervalMs: 15 * MIN })).not.toThrow()
  })

  it('marks the password field as sensitive', () => {
    const field = adapter.getConfigurationSchema().fields.find((f) => f.name === 'password')
    expect(field?.sensitive).toBe(true)
  })
})

describe('porscheCredentialsFromEnv', () => {
  it('reads PORSCHE_EMAIL and PORSCHE_PASSWORD', () => {
    expect(porscheCredentialsFromEnv(ENV)).toEqual({
      email: TEST_EMAIL,
      password: TEST_PASSWORD,
    })
  })

  it('returns null when either is missing or blank', () => {
    expect(porscheCredentialsFromEnv({ PORSCHE_EMAIL: TEST_EMAIL })).toBeNull()
    expect(porscheCredentialsFromEnv({ PORSCHE_EMAIL: ' ', PORSCHE_PASSWORD: 'x' })).toBeNull()
  })
})

describe('PorscheAdapter connect', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('fails with INVALID_CONFIG and makes no request when no credentials are available', async () => {
    const { adapter, fetchMock } = make({}, {})
    const err = await adapter.connect({}).catch((e) => e)
    expect(err).toMatchObject({ code: ErrorCode.INVALID_CONFIG })
    expect(err.message).toContain('PORSCHE_EMAIL')
    expect(fetchMock).not.toHaveBeenCalled()
  })

  it('logs in, picks the only vehicle, reads the stored overview once and pushes the state', async () => {
    const { adapter, overviewCalls } = make()
    const onState = vi.fn()
    adapter.onStateUpdate = onState
    await adapter.connect({})
    expect(overviewCalls()).toBe(1)
    expect(onState).toHaveBeenCalledTimes(1)
    const state = onState.mock.calls[0][0] as PorscheState
    expect(state.socPercent).toBe(64)
    expect(JSON.stringify(state)).not.toContain(PLACEHOLDER_VIN)
    expect(JSON.stringify(state)).not.toContain('PLACEHOLDER NAME')
    expect(adapter.getStatus()).toBe('connected')
    await adapter.disconnect()
  })

  it('prefers config credentials over the environment', async () => {
    const { adapter, requests } = make({}, {})
    await adapter.connect({
      email: 'config@example.invalid',
      password: 'config-placeholder',
    })
    expect(requests.find((r) => r.url.pathname === '/u/login/identifier')?.body?.get('username')).toBe(
      'config@example.invalid'
    )
    await adapter.disconnect()
  })

  it('polls every 32 minutes and not sooner', async () => {
    const { adapter, overviewCalls } = make()
    await adapter.connect({})
    await vi.advanceTimersByTimeAsync(32 * MIN - 1)
    expect(overviewCalls()).toBe(1)
    await vi.advanceTimersByTimeAsync(1)
    expect(overviewCalls()).toBe(2)
    await adapter.disconnect()
    await vi.advanceTimersByTimeAsync(64 * MIN)
    expect(overviewCalls()).toBe(2)
  })

  it('only POSTs to the identity server and only GETs from the vehicle API', async () => {
    const { adapter, requests } = make()
    await adapter.connect({})
    await vi.advanceTimersByTimeAsync(3 * 32 * MIN)
    await adapter.disconnect()
    for (const r of requests) {
      if (r.method === 'POST') expect(r.url.host).toBe('identity.porsche.com')
      if (r.url.host === 'api.ppa.porsche.com') {
        expect(r.method).toBe('GET')
        expect(r.url.pathname).not.toContain('/commands')
        expect(r.url.searchParams.has('wakeUpJob')).toBe(false)
      }
    }
  })

  it('requires a configured VIN when the account has several vehicles', async () => {
    const vehicles = [...VEHICLE_LIST, { ...VEHICLE_LIST[0], vin: OTHER_VIN }]
    const { adapter } = make({ vehicles })
    const err = await adapter.connect({}).catch((e) => e)
    expect(err).toMatchObject({ code: ErrorCode.INVALID_CONFIG })
    expect(err.message).not.toContain(PLACEHOLDER_VIN)

    const second = make({ vehicles })
    await second.adapter.connect({ vin: OTHER_VIN })
    expect(second.requests.at(-1)!.url.pathname).toBe(`/app/connect/v1/vehicles/${OTHER_VIN}`)
    await second.adapter.disconnect()
  })

  it('fails when the configured VIN is not on the account', async () => {
    const { adapter } = make()
    await expect(adapter.connect({ vin: OTHER_VIN })).rejects.toMatchObject({
      code: ErrorCode.INVALID_CONFIG,
    })
  })

  it('stops at a captcha and does not retry the login on later ticks', async () => {
    const { adapter, requests } = make({ identifierStatus: 400 })
    const err = await adapter.connect({}).catch((e) => e)
    expect(err).toMatchObject({
      code: ErrorCode.UNAUTHORIZED,
      details: { reason: 'captcha_required' },
    })
    const before = requests.length
    await vi.advanceTimersByTimeAsync(5 * 32 * MIN)
    expect(requests.length).toBe(before)
  })

  it('reports a rate-limited poll as an error and recovers on the next tick', async () => {
    let fail = true
    const { adapter } = make({
      apiStatus: (r) => (fail && r.url.pathname.includes(PLACEHOLDER_VIN) ? 429 : undefined),
    })
    const onState = vi.fn()
    adapter.onStateUpdate = onState
    await adapter.connect({})
    expect(onState).not.toHaveBeenCalled()
    expect(adapter.getStatus()).toBe('error')
    expect(adapter.getLastError()?.message).toMatch(/429|rate/i)
    fail = false
    await vi.advanceTimersByTimeAsync(32 * MIN)
    expect(onState).toHaveBeenCalledTimes(1)
    expect(adapter.getStatus()).toBe('connected')
    await adapter.disconnect()
  })

  it('throws from fetchState when not connected', async () => {
    await expect(new PorscheAdapter().fetchState()).rejects.toMatchObject({
      code: ErrorCode.CONNECTION_FAILED,
    })
  })
})

describe('mapPorscheOverview', () => {
  it('prefers chargingPowerkW, because newer payloads leave chargingPower at 0', () => {
    const state = mapPorscheOverview({
      measurements: [
        {
          key: 'CHARGING_SUMMARY',
          status: { isEnabled: true },
          value: { status: 'CHARGING' },
        },
        {
          key: 'CHARGING_RATE',
          status: { isEnabled: true },
          value: { chargingPowerkW: 3.9, chargingPower: 0 },
        },
      ],
    })
    expect(state.chargingPowerKw).toBe(3.9)
  })

  it('maps the newer payload (direct charging, CHARGING_RATE in kW)', () => {
    const s = mapPorscheOverview(OVERVIEW_DIRECT_CHARGING)
    expect(s).toMatchObject({
      online: true,
      socPercent: 64,
      electricRangeKm: 251,
      chargingStatus: 'CHARGING',
      pluggedIn: true,
      charging: true,
      chargingPowerKw: 10.8,
      chargingMode: 'DIRECT',
      directChargingActive: true,
      targetSocPercent: 80,
      chargingEndsAt: '2026-11-15T18:30:00.000+01:00',
      activeChargingProfile: null,
      climatisationActive: false,
      climatisationTargetC: 20,
      vehicleReportedAt: '2026-11-15T13:02:11Z',
      remoteAccessEnabled: true,
      privacyMode: false,
      modelName: 'Taycan 4S',
      modelYear: '2021',
      fieldMappingVerified: false,
    })
    expect(s.unavailableFields).toEqual(['activeChargingProfile'])
  })

  it('maps the older payload (profiles, target SoC inside the active profile)', () => {
    const s = mapPorscheOverview(OVERVIEW_PROFILE_UNPLUGGED)
    expect(s).toMatchObject({
      socPercent: 41,
      chargingStatus: 'NOT_PLUGGED',
      pluggedIn: false,
      charging: false,
      chargingPowerKw: null,
      chargingMode: 'PROFILE',
      directChargingActive: false,
      targetSocPercent: 30,
      activeChargingProfile: { id: 5, minSocPercent: 30 },
      climatisationActive: true,
      climatisationTargetC: 21,
      chargingEndsAt: null,
      vehicleReportedAt: null,
    })
    expect(s.unavailableFields).toEqual(
      expect.arrayContaining(['chargingPowerKw', 'chargingEndsAt', 'vehicleReportedAt', 'remoteAccessEnabled'])
    )
  })

  it('takes the target SoC from CHARGING_SETTINGS when departures are used', () => {
    const s = mapPorscheOverview({
      measurements: [
        {
          key: 'CHARGING_SUMMARY',
          status: { isEnabled: true },
          value: { status: 'NOT_CHARGING', mode: 'CYCLIC_DEPARTURE' },
        },
        {
          key: 'CHARGING_SETTINGS',
          status: { isEnabled: true },
          value: { targetSoc: 85 },
        },
        { key: 'DEPARTURES', status: { isEnabled: true }, value: { list: [] } },
      ],
    })
    expect(s).toMatchObject({
      targetSocPercent: 85,
      pluggedIn: true,
      charging: false,
      directChargingActive: false,
    })
  })

  it('reports zero power when CHARGING_RATE is present but the car is not charging', () => {
    const s = mapPorscheOverview({
      measurements: [
        {
          key: 'CHARGING_SUMMARY',
          status: { isEnabled: true },
          value: { status: 'CHARGING_COMPLETED' },
        },
        {
          key: 'CHARGING_RATE',
          status: { isEnabled: true },
          value: { lastModified: '2026-11-15T00:00:00Z' },
        },
      ],
    })
    expect(s).toMatchObject({
      pluggedIn: true,
      charging: false,
      chargingPowerKw: 0,
    })
  })

  it('leaves plug and charging state null for an unknown status', () => {
    const s = mapPorscheOverview({
      measurements: [
        {
          key: 'CHARGING_SUMMARY',
          status: { isEnabled: true },
          value: { status: 'SOMETHING_NEW' },
        },
      ],
    })
    expect(s).toMatchObject({
      chargingStatus: 'SOMETHING_NEW',
      pluggedIn: null,
      charging: null,
    })
  })

  it('ignores disabled measurements and survives an empty payload', () => {
    const s = mapPorscheOverview({
      measurements: [
        {
          key: 'BATTERY_LEVEL',
          status: { isEnabled: false },
          value: { percent: 99 },
        },
      ],
    })
    expect(s.socPercent).toBeNull()
    expect(mapPorscheOverview({}).unavailableFields).toContain('socPercent')
  })
})

describe('mapPorscheOverview while the car waits for its schedule', () => {
  it('reports plugged in and not charging', () => {
    const state = mapPorscheOverview({
      measurements: [{ key: 'CHARGING_SUMMARY', status: { isEnabled: true }, value: { status: 'CHARGING_PAUSED' } }],
    })
    expect(state).toMatchObject({ pluggedIn: true, charging: false })
  })
})

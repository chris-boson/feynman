// @vitest-environment node
import { describe, it, expect, vi } from 'vitest'
import { CHARGING_COMMAND_KEYS, OVERVIEW_MEASUREMENTS, PorscheClient } from '@/lib/integrations/adapters/porsche/client'
import { ErrorCode } from '@/lib/integrations/types'
import {
  OVERVIEW_DIRECT_CHARGING,
  PLACEHOLDER_VIN,
  VEHICLE_LIST,
  fakePorsche,
  type FakePorscheOptions,
} from './fixtures'

function setup(opts: FakePorscheOptions = {}) {
  const fake = fakePorsche(opts)
  let n = 0
  const session = {
    getAccessToken: vi.fn(async () => `token-${n}`),
    invalidate: vi.fn(() => {
      n++
    }),
  }
  const client = new PorscheClient(session, fake.fetchMock as unknown as typeof fetch)
  return { ...fake, client, session }
}

describe('PorscheClient', () => {
  it('lists vehicles with the bearer token and app headers', async () => {
    const { client, requests } = setup()
    await expect(client.listVehicles()).resolves.toEqual(VEHICLE_LIST)
    const req = requests[0]
    expect(req.method).toBe('GET')
    expect(req.url.href).toBe('https://api.ppa.porsche.com/app/connect/v1/vehicles')
    expect(req.headers.get('authorization')).toBe('Bearer token-0')
    expect(req.headers.get('user-agent')).toMatch(/de\.porsche\.one/)
    expect(req.headers.get('x-client-id')).toBeTruthy()
    expect(req.headers.get('accept-encoding')).toBe('gzip, deflate')
  })

  it('reads the stored overview with only the mapped measurements and never wakes the car', async () => {
    const { client, requests } = setup()
    await expect(client.getStoredOverview(PLACEHOLDER_VIN)).resolves.toEqual(OVERVIEW_DIRECT_CHARGING)
    const url = requests[0].url
    expect(url.pathname).toBe(`/app/connect/v1/vehicles/${PLACEHOLDER_VIN}`)
    expect(url.searchParams.getAll('mf')).toEqual([...OVERVIEW_MEASUREMENTS])
    expect(url.searchParams.has('wakeUpJob')).toBe(false)
    expect(url.searchParams.has('cf')).toBe(false)
    expect(OVERVIEW_MEASUREMENTS).not.toContain('GPS_LOCATION')
  })

  it('can ask which charging commands the car exposes, still as a plain GET', async () => {
    const { client, requests } = setup()
    await client.getStoredOverview(PLACEHOLDER_VIN, {
      commands: CHARGING_COMMAND_KEYS,
    })
    const req = requests[0]
    expect(req.method).toBe('GET')
    expect(req.url.pathname).not.toContain('/commands')
    expect(req.url.searchParams.getAll('cf')).toEqual([...CHARGING_COMMAND_KEYS])
  })

  it('invalidates the token and retries once on 401', async () => {
    const { client, requests, session } = setup({
      apiStatus: (_r, i) => (i === 0 ? 401 : undefined),
    })
    await client.listVehicles()
    expect(session.invalidate).toHaveBeenCalledTimes(1)
    expect(requests.map((r) => r.headers.get('authorization'))).toEqual(['Bearer token-0', 'Bearer token-1'])
  })

  it('gives up after a second 401', async () => {
    const { client, requests } = setup({ apiStatus: () => 401 })
    await expect(client.listVehicles()).rejects.toMatchObject({
      code: ErrorCode.UNAUTHORIZED,
    })
    expect(requests).toHaveLength(2)
  })

  it.each([
    [429, ErrorCode.NETWORK_ERROR, /429|rate/i],
    [408, ErrorCode.NETWORK_ERROR, /unavailable|408/i],
    [503, ErrorCode.NETWORK_ERROR, /503/],
  ])('fails on HTTP %s without retrying and without the VIN in the message', async (status, code, msg) => {
    const { client, requests } = setup({ apiStatus: () => status })
    const err = await client.getStoredOverview(PLACEHOLDER_VIN).catch((e) => e)
    expect(err).toMatchObject({ code, recoverable: true })
    expect(err.message).toMatch(msg)
    expect(JSON.stringify(err.toJSON())).not.toContain(PLACEHOLDER_VIN)
    expect(requests).toHaveLength(1)
  })

  it('wraps network failures without leaking the URL', async () => {
    const fetchMock = vi.fn(async () => {
      throw new TypeError(`fetch failed for https://api.ppa.porsche.com/app/connect/v1/vehicles/${PLACEHOLDER_VIN}`)
    })
    const client = new PorscheClient(
      { getAccessToken: async () => 't', invalidate: () => {} },
      fetchMock as unknown as typeof fetch
    )
    const err = await client.getStoredOverview(PLACEHOLDER_VIN).catch((e) => e)
    expect(err).toMatchObject({
      code: ErrorCode.NETWORK_ERROR,
      recoverable: true,
    })
    expect(err.message).not.toContain(PLACEHOLDER_VIN)
  })
})

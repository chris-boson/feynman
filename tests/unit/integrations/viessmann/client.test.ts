import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { fetchEntity, fetchAllEntities } from '@/lib/integrations/adapters/viessmann/client'
import { VIESSMANN_ENTITIES } from '@/lib/integrations/adapters/viessmann/types'
import { ErrorCode } from '@/lib/integrations/types'
import {
  ENTITY_PATHS,
  SAMPLE_ENTITIES,
  TEST_HOST,
  bridgeFetch,
  brokenJsonResponse,
  jsonResponse,
} from './fixtures'

describe('Viessmann bridge client', () => {
  let fetchMock: ReturnType<typeof vi.fn>

  beforeEach(() => {
    fetchMock = vi.fn()
    vi.stubGlobal('fetch', fetchMock)
  })

  afterEach(() => {
    vi.unstubAllGlobals()
  })

  describe('fetchEntity', () => {
    it('GETs /<domain>/<name> over plain HTTP and returns the body', async () => {
      const body = SAMPLE_ENTITIES['sensor/boiler_temperature']
      fetchMock.mockResolvedValue(jsonResponse(body))
      await expect(fetchEntity(TEST_HOST, 'sensor', 'boiler_temperature')).resolves.toEqual(body)
      expect(fetchMock).toHaveBeenCalledTimes(1)
      const [url, init] = fetchMock.mock.calls[0]
      expect(url).toBe('http://viessmann-bridge.local/sensor/boiler_temperature')
      expect(init?.method ?? 'GET').toBe('GET')
      expect(init?.body).toBeUndefined()
    })

    it('returns null when the bridge does not know the entity (404)', async () => {
      fetchMock.mockResolvedValue(jsonResponse({}, { status: 404 }))
      await expect(fetchEntity(TEST_HOST, 'sensor', 'burner_modulation')).resolves.toBeNull()
    })

    it('throws a recoverable NETWORK_ERROR without retrying when the bridge is unreachable', async () => {
      fetchMock.mockRejectedValue(new TypeError('fetch failed'))
      const err = await fetchEntity(TEST_HOST, 'sensor', 'boiler_temperature').catch((e) => e)
      expect(err).toMatchObject({ code: ErrorCode.NETWORK_ERROR, recoverable: true })
      expect(err.message).not.toContain(TEST_HOST)
      expect(fetchMock).toHaveBeenCalledTimes(1)
    })

    it('reports other HTTP errors with their status', async () => {
      fetchMock.mockResolvedValue(jsonResponse({}, { status: 500 }))
      await expect(fetchEntity(TEST_HOST, 'sensor', 'boiler_temperature')).rejects.toMatchObject({
        code: ErrorCode.NETWORK_ERROR,
        message: expect.stringContaining('500'),
      })
    })

    it('throws on an unparseable body', async () => {
      fetchMock.mockResolvedValue(brokenJsonResponse())
      await expect(fetchEntity(TEST_HOST, 'sensor', 'boiler_temperature')).rejects.toMatchObject({
        code: ErrorCode.NETWORK_ERROR,
      })
    })
  })

  describe('fetchAllEntities', () => {
    it('reads every expected entity one after another, keyed by state field', async () => {
      fetchMock.mockImplementation(bridgeFetch())
      const result = await fetchAllEntities(TEST_HOST)
      const urls = fetchMock.mock.calls.map(([url]) => String(url))
      expect(urls).toEqual(ENTITY_PATHS.map((path) => `http://viessmann-bridge.local/${path}`))
      expect(Object.keys(result).sort()).toEqual(Object.keys(VIESSMANN_ENTITIES).sort())
      expect(result.boilerTempC).toEqual(SAMPLE_ENTITIES['sensor/boiler_temperature'])
    })

    it('does not overlap requests (the ESP serves few connections at once)', async () => {
      let inFlight = 0
      let maxInFlight = 0
      const serve = bridgeFetch()
      fetchMock.mockImplementation(async (url: string) => {
        inFlight++
        maxInFlight = Math.max(maxInFlight, inFlight)
        await Promise.resolve()
        inFlight--
        return serve(url)
      })
      await fetchAllEntities(TEST_HOST)
      expect(maxInFlight).toBe(1)
    })

    it('stops at the first network error instead of trying every entity', async () => {
      fetchMock.mockRejectedValue(new TypeError('fetch failed'))
      await expect(fetchAllEntities(TEST_HOST)).rejects.toMatchObject({ code: ErrorCode.NETWORK_ERROR })
      expect(fetchMock).toHaveBeenCalledTimes(1)
    })

    it('returns null for entities the bridge does not expose', async () => {
      fetchMock.mockImplementation(bridgeFetch({ 'sensor/burner_modulation': undefined }))
      const result = await fetchAllEntities(TEST_HOST)
      expect(result.modulationPercent).toBeNull()
      expect(result.boilerTempC).not.toBeNull()
    })
  })
})

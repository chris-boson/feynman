import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { fetchMyPvData, fetchMyPvDeviceInfo } from '@/lib/integrations/adapters/mypv/client'
import { ErrorCode } from '@/lib/integrations/types'
import {
  REAL_DATA,
  REAL_DEVICE_INFO,
  TEST_HOST,
  brokenJsonResponse,
  jsonResponse,
} from './fixtures'

describe('my-PV client', () => {
  let fetchMock: ReturnType<typeof vi.fn>

  beforeEach(() => {
    fetchMock = vi.fn()
    vi.stubGlobal('fetch', fetchMock)
  })

  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it('GETs /mypv_dev.jsn over plain HTTP', async () => {
    fetchMock.mockResolvedValue(jsonResponse(REAL_DEVICE_INFO))
    const info = await fetchMyPvDeviceInfo(TEST_HOST)
    expect(info).toEqual(REAL_DEVICE_INFO)
    expect(fetchMock).toHaveBeenCalledTimes(1)
    const [url, init] = fetchMock.mock.calls[0]
    expect(url).toBe('http://heating-rod.local/mypv_dev.jsn')
    expect(init?.method ?? 'GET').toBe('GET')
  })

  it('GETs /data.jsn', async () => {
    fetchMock.mockResolvedValue(jsonResponse(REAL_DATA))
    const data = await fetchMyPvData(TEST_HOST)
    expect(data).toEqual(REAL_DATA)
    expect(fetchMock.mock.calls[0][0]).toBe('http://heating-rod.local/data.jsn')
  })

  it('retries once when the first request is rejected (flaky repeater)', async () => {
    fetchMock
      .mockRejectedValueOnce(new TypeError('fetch failed'))
      .mockResolvedValueOnce(jsonResponse(REAL_DATA))
    await expect(fetchMyPvData(TEST_HOST)).resolves.toEqual(REAL_DATA)
    expect(fetchMock).toHaveBeenCalledTimes(2)
  })

  it('retries once on a non-OK status', async () => {
    fetchMock
      .mockResolvedValueOnce(jsonResponse({}, { status: 503 }))
      .mockResolvedValueOnce(jsonResponse(REAL_DATA))
    await expect(fetchMyPvData(TEST_HOST)).resolves.toEqual(REAL_DATA)
    expect(fetchMock).toHaveBeenCalledTimes(2)
  })

  it('retries once on an unparseable body', async () => {
    fetchMock
      .mockResolvedValueOnce(brokenJsonResponse())
      .mockResolvedValueOnce(jsonResponse(REAL_DATA))
    await expect(fetchMyPvData(TEST_HOST)).resolves.toEqual(REAL_DATA)
    expect(fetchMock).toHaveBeenCalledTimes(2)
  })

  it('throws a recoverable NETWORK_ERROR after two failed attempts, without the host in the message', async () => {
    fetchMock.mockRejectedValue(new TypeError('fetch failed'))
    const err = await fetchMyPvData(TEST_HOST).catch((e) => e)
    expect(err).toMatchObject({ code: ErrorCode.NETWORK_ERROR, recoverable: true })
    expect(err.message).not.toContain(TEST_HOST)
    expect(fetchMock).toHaveBeenCalledTimes(2)
  })

  it('reports the HTTP status when both attempts return non-OK', async () => {
    fetchMock.mockResolvedValue(jsonResponse({}, { status: 404 }))
    await expect(fetchMyPvData(TEST_HOST)).rejects.toMatchObject({
      code: ErrorCode.NETWORK_ERROR,
      message: expect.stringContaining('404'),
    })
    expect(fetchMock).toHaveBeenCalledTimes(2)
  })
})

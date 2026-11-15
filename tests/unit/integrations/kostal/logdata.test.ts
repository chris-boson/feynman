import { describe, it, expect, vi, beforeEach } from 'vitest'
import { readFileSync } from 'fs'
import { resolve } from 'path'
import {
  fetchLogData,
  integrateWh,
  parseLogData,
  type LogRow,
} from '@/lib/integrations/adapters/kostal/logdata'
import { ErrorCode } from '@/lib/integrations/types'

// Trimmed real log from 2026-11-15 (UTC 08:20–09:55): 20 five-minute rows plus one two-hourly counter row.
const SAMPLE = readFileSync(resolve(__dirname, 'fixtures/logdata-sample.txt'), 'utf8')

const HEADER = [
  'Zeit', 'DC1 P', 'DC2 P', 'DC3 P', 'SOC H', 'HC1 P', 'HC2 P', 'HC3 P', 'total E',
].join('\t')

function logText(...dataLines: string[]): string {
  return ['Wechselrichter Logdaten', 'Wechselrichter Nr:\t1', 'Name:\tx', 'akt. Zeit:\t0', '', 'Logdaten', HEADER, ...dataLines, ''].join('\n')
}

function row(t: number, overrides: Partial<LogRow> = {}): LogRow {
  return {
    t: new Date(t * 1000),
    pvW: 0,
    batteryW: 0,
    socPercent: 50,
    homeFromBatteryW: 0,
    homeFromPvW: 0,
    homeFromGridW: 0,
    acW: 0,
    houseW: 0,
    ...overrides,
  }
}

describe('parseLogData', () => {
  it('parses every five-minute row of the real sample and skips the header block', () => {
    const rows = parseLogData(SAMPLE)
    expect(rows).toHaveLength(20)
  })

  it('reads Zeit as a UTC unix timestamp', () => {
    const rows = parseLogData(SAMPLE)
    expect(rows[0].t.toISOString()).toBe('2026-11-15T08:20:07.000Z')
  })

  it('maps the columns of a real row', () => {
    const rows = parseLogData(SAMPLE)
    const discharging = rows.find((r) => r.t.getTime() === 1794736215 * 1000)
    expect(discharging).toEqual({
      t: new Date(1794736215 * 1000),
      pvW: 1277,
      batteryW: 988,
      socPercent: 7,
      homeFromBatteryW: 1027,
      homeFromPvW: 1143,
      homeFromGridW: 8,
      acW: 2179,
      houseW: 2190,
    })
  })

  it('keeps the battery sign: negative while charging from PV surplus', () => {
    const rows = parseLogData(SAMPLE)
    const charging = rows.find((r) => r.t.getTime() === 1794735612 * 1000)!
    expect(charging.batteryW).toBe(-617)
    expect(charging.pvW).toBeGreaterThan(charging.homeFromPvW!)
  })

  it('drops the two-hourly counter-only rows', () => {
    const rows = parseLogData(SAMPLE)
    expect(rows.some((r) => r.t.getTime() === 1794733604 * 1000)).toBe(false)
  })

  it('treats "-" and missing trailing fields as null, but keeps -0 and negative numbers', () => {
    const [r] = parseLogData(logText('100\t-\t-0\t-19\t5'))
    expect(r.pvW).toBe(0)
    expect(r.batteryW).toBe(-19)
    expect(r.socPercent).toBe(5)
    expect(r.homeFromBatteryW).toBeNull()
    expect(r.homeFromPvW).toBeNull()
    expect(r.homeFromGridW).toBeNull()
  })

  it('returns null PV only when both PV inputs are missing', () => {
    const [r] = parseLogData(logText('100\t-\t-\t1\t5\t1\t2\t3'))
    expect(r.pvW).toBeNull()
  })

  it('finds columns by header name regardless of position', () => {
    const text = [
      'Zeit\tHC3 P\tSOC H\tUnknown X\tDC1 P',
      '100\t300\t42\t999\t1500',
    ].join('\n')
    const [r] = parseLogData(text)
    expect(r).toEqual({
      t: new Date(100_000),
      pvW: 1500,
      batteryW: null,
      socPercent: 42,
      homeFromBatteryW: null,
      homeFromPvW: null,
      homeFromGridW: 300,
      acW: null,
      houseW: null,
    })
  })

  it('returns no rows for text without a column header', () => {
    expect(parseLogData('')).toEqual([])
    expect(parseLogData('Wechselrichter Logdaten\n')).toEqual([])
  })
})

describe('integrateWh', () => {
  it('integrates the real sample with the trailing-interval convention', () => {
    const rows = parseLogData(SAMPLE)
    expect(integrateWh(rows, 'homeFromPvW')).toBeCloseTo(929.22, 1)
    expect(integrateWh(rows, 'homeFromGridW')).toBeCloseTo(385.74, 1)
    expect(integrateWh(rows, 'homeFromBatteryW')).toBeCloseTo(143.58, 1)
    expect(integrateWh(rows, 'pvW')).toBeCloseTo(1241.47, 1)
  })

  it('counts each row over the interval since the previous row; the first row adds nothing', () => {
    const rows = [row(0, { pvW: 9999 }), row(300, { pvW: 1200 }), row(600, { pvW: 600 })]
    expect(integrateWh(rows, 'pvW')).toBeCloseTo(100 + 50)
  })

  it('counts a null value as zero', () => {
    const rows = [row(0), row(300, { pvW: null }), row(600, { pvW: 1200 })]
    expect(integrateWh(rows, 'pvW')).toBeCloseTo(100)
  })

  it('counts only one nominal interval for a row after a gap', () => {
    const rows = [row(0), row(300, { pvW: 1200 }), row(3900, { pvW: 1200 })]
    expect(integrateWh(rows, 'pvW')).toBeCloseTo(200)
  })

  it('returns 0 for fewer than two rows', () => {
    expect(integrateWh([], 'pvW')).toBe(0)
    expect(integrateWh([row(0, { pvW: 1000 })], 'pvW')).toBe(0)
  })
})

describe('fetchLogData', () => {
  beforeEach(() => {
    vi.restoreAllMocks()
  })

  it('POSTs the date range to /api/v1/logdata/download with the session header', async () => {
    const fetchMock = vi.fn().mockResolvedValue({ ok: true, status: 200, text: async () => SAMPLE })
    vi.stubGlobal('fetch', fetchMock)

    const text = await fetchLogData('192.168.1.1', 'my-session', '2026-11-14', '2026-11-15')

    expect(text).toBe(SAMPLE)
    expect(fetchMock).toHaveBeenCalledTimes(1)
    const [url, init] = fetchMock.mock.calls[0]
    expect(url).toBe('http://192.168.1.1/api/v1/logdata/download')
    expect(init.method).toBe('POST')
    expect(init.headers).toEqual({
      'Content-Type': 'application/json',
      'Authorization': 'Session my-session',
    })
    expect(JSON.parse(init.body)).toEqual({ begin: '2026-11-14', end: '2026-11-15' })
  })

  it('rejects malformed dates before any request', async () => {
    const fetchMock = vi.fn()
    vi.stubGlobal('fetch', fetchMock)

    await expect(fetchLogData('192.168.1.1', 'sid', '2026-11-1', '2026-11-15')).rejects.toMatchObject({
      code: ErrorCode.INVALID_CONFIG,
    })
    expect(fetchMock).not.toHaveBeenCalled()
  })

  it('throws UNAUTHORIZED on 401', async () => {
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({ ok: false, status: 401 }))
    await expect(fetchLogData('192.168.1.1', 'sid', '2026-11-15', '2026-11-15')).rejects.toMatchObject({
      code: ErrorCode.UNAUTHORIZED,
    })
  })

  it('throws NETWORK_ERROR on other HTTP errors', async () => {
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({ ok: false, status: 500 }))
    await expect(fetchLogData('192.168.1.1', 'sid', '2026-11-15', '2026-11-15')).rejects.toMatchObject({
      code: ErrorCode.NETWORK_ERROR,
    })
  })

  it('throws a recoverable NETWORK_ERROR when the inverter is unreachable', async () => {
    vi.stubGlobal('fetch', vi.fn().mockRejectedValue(new TypeError('fetch failed')))
    await expect(fetchLogData('192.168.1.1', 'sid', '2026-11-15', '2026-11-15')).rejects.toMatchObject({
      code: ErrorCode.NETWORK_ERROR,
      recoverable: true,
    })
  })
})

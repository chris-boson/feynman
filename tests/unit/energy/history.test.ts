import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { mkdtempSync, rmSync, existsSync, readFileSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { getDayHistory, berlinDate, isValidDate } from '@/lib/energy/history'

const row = (t: string) => ({
  t: new Date(t),
  pvW: 100,
  batteryW: 0,
  socPercent: 5,
  homeFromBatteryW: 0,
  homeFromPvW: 100,
  homeFromGridW: 400,
})

describe('getDayHistory', () => {
  let cacheDir: string
  beforeEach(() => {
    cacheDir = mkdtempSync(join(tmpdir(), 'history-test-'))
  })
  afterEach(() => rmSync(cacheDir, { recursive: true, force: true }))

  it('fetches a finished day once and serves it from the disk cache afterwards', async () => {
    const fetchDay = vi.fn(async () => [row('2026-11-13T23:00:00Z')])
    const first = await getDayHistory('2026-11-14', { fetchDay, cacheDir, today: '2026-11-15' })
    const second = await getDayHistory('2026-11-14', { fetchDay, cacheDir, today: '2026-11-15' })
    expect(fetchDay).toHaveBeenCalledTimes(1)
    expect(first.cached).toBe(false)
    expect(second.cached).toBe(true)
    expect(second.rows[0].t).toEqual(new Date('2026-11-13T23:00:00Z'))
    expect(existsSync(join(cacheDir, '2026-11-14.json'))).toBe(true)
  })

  it('never caches today', async () => {
    const fetchDay = vi.fn(async () => [row('2026-11-15T08:00:00Z')])
    await getDayHistory('2026-11-15', { fetchDay, cacheDir, today: '2026-11-15' })
    await getDayHistory('2026-11-15', { fetchDay, cacheDir, today: '2026-11-15' })
    expect(fetchDay).toHaveBeenCalledTimes(2)
    expect(existsSync(join(cacheDir, '2026-11-15.json'))).toBe(false)
  })

  it('does not cache an empty finished day (inverter may have been unreachable)', async () => {
    const fetchDay = vi.fn(async () => [])
    await getDayHistory('2026-11-10', { fetchDay, cacheDir, today: '2026-11-15' })
    expect(existsSync(join(cacheDir, '2026-11-10.json'))).toBe(false)
  })

  it('rejects future days without fetching', async () => {
    const fetchDay = vi.fn(async () => [])
    await expect(getDayHistory('2026-11-16', { fetchDay, cacheDir, today: '2026-11-15' })).rejects.toThrow(/future/)
    expect(fetchDay).not.toHaveBeenCalled()
  })

  it('writes cache files as JSON rows', async () => {
    await getDayHistory('2026-11-14', { fetchDay: async () => [row('2026-11-14T10:00:00Z')], cacheDir, today: '2026-11-15' })
    const parsed = JSON.parse(readFileSync(join(cacheDir, '2026-11-14.json'), 'utf8'))
    expect(parsed.rows).toHaveLength(1)
  })
})

describe('berlinDate', () => {
  it('uses the Europe/Berlin calendar day, not UTC', () => {
    expect(berlinDate(new Date('2026-11-14T23:30:00Z'))).toBe('2026-11-15')
    expect(berlinDate(new Date('2026-07-14T22:30:00Z'))).toBe('2026-07-15')
  })
})

describe('isValidDate', () => {
  it('accepts YYYY-MM-DD real dates only', () => {
    expect(isValidDate('2026-11-14')).toBe(true)
    expect(isValidDate('2026-02-30')).toBe(false)
    expect(isValidDate('../etc')).toBe(false)
  })
})

import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { mkdtempSync, rmSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import type { LogRow } from '@/lib/integrations/adapters/kostal/logdata'
import { createDayStore } from '@/lib/energy/day-store'
import { createLogQueue } from '@/lib/energy/log-queue'
import { createHistoryService, NotConnectedError } from '@/lib/energy/history-service'
import { defaultSettings } from '@/lib/settings'

const NOW = new Date('2026-11-15T14:00:00+01:00')
const rowAt = (iso: string): LogRow => ({
  t: new Date(iso),
  pvW: 100,
  batteryW: 0,
  socPercent: 5,
  homeFromBatteryW: 0,
  homeFromPvW: 100,
  homeFromGridW: 400,
  acW: 100,
  houseW: 500,
})

describe('createHistoryService', () => {
  let dir: string
  let fetchLogRange: ReturnType<typeof vi.fn>
  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), 'history-service-'))
    fetchLogRange = vi.fn(async (b: string) => [
      rowAt(`${b}T10:00:00+01:00`),
      rowAt(`${b}T10:05:00+01:00`),
      rowAt('2026-11-15T00:00:07+01:00'),
    ])
  })
  afterEach(() => rmSync(dir, { recursive: true, force: true }))

  const make = (connected = true) =>
    createHistoryService({
      store: createDayStore(dir),
      queue: createLogQueue(),
      fetchLogRange: connected ? (fetchLogRange as never) : null,
      settings: defaultSettings(),
      now: () => NOW,
    })

  it('fetches a finished day with the next day, keeps only its own rows, and caches it', async () => {
    const day = await make().getDay('2026-11-14')
    expect(fetchLogRange).toHaveBeenCalledWith('2026-11-14', '2026-11-15')
    expect(day.rows).toHaveLength(3)
    expect(day.cached).toBe(false)
    const again = await make().getDay('2026-11-14')
    expect(again.cached).toBe(true)
    expect(fetchLogRange).toHaveBeenCalledTimes(1)
  })

  it('reuses a fresh uncached day from memory for two minutes, including concurrent requests', async () => {
    const recent = new Map()
    let clock = NOW.getTime()
    const svc = () =>
      createHistoryService({
        store: createDayStore(dir),
        queue: createLogQueue(),
        fetchLogRange: fetchLogRange as never,
        settings: defaultSettings(),
        now: () => new Date(clock),
        recent,
      })
    await Promise.all([svc().getDay('2026-11-15'), svc().getDay('2026-11-15')])
    expect(fetchLogRange).toHaveBeenCalledTimes(1)
    clock += 119_000
    await svc().getDay('2026-11-15')
    expect(fetchLogRange).toHaveBeenCalledTimes(1)
    clock += 2_000
    await svc().getDay('2026-11-15')
    expect(fetchLogRange).toHaveBeenCalledTimes(2)
  })

  it('drops stale entries when it stores a new one', async () => {
    const recent = new Map()
    let clock = NOW.getTime()
    const svc = () =>
      createHistoryService({
        store: createDayStore(dir),
        queue: createLogQueue(),
        fetchLogRange: fetchLogRange as never,
        settings: defaultSettings(),
        now: () => new Date(clock),
        recent,
      })
    await svc().getDay('2026-11-15')
    clock += 121_000
    await svc().getDay('2026-11-10')
    expect(Array.from(recent.keys())).toEqual(['2026-11-10'])
  })

  it('forgets a failed fetch so the next request retries', async () => {
    const recent = new Map()
    fetchLogRange.mockRejectedValueOnce(new Error('boom'))
    const svc = () =>
      createHistoryService({
        store: createDayStore(dir),
        queue: createLogQueue(),
        fetchLogRange: fetchLogRange as never,
        settings: defaultSettings(),
        now: () => NOW,
        recent,
      })
    await expect(svc().getDay('2026-11-15')).rejects.toThrow('boom')
    await expect(svc().getDay('2026-11-15')).resolves.toMatchObject({ date: '2026-11-15' })
  })

  it('never caches today', async () => {
    await make().getDay('2026-11-15')
    await make().getDay('2026-11-15')
    expect(fetchLogRange).toHaveBeenCalledTimes(2)
    expect(fetchLogRange).toHaveBeenCalledWith('2026-11-15', '2026-11-15')
  })

  it('serves cached days while the inverter is offline, and says so otherwise', async () => {
    await make().getDay('2026-11-14')
    await expect(make(false).getDay('2026-11-14')).resolves.toMatchObject({ cached: true })
    await expect(make(false).getDay('2026-11-13')).rejects.toBeInstanceOf(NotConnectedError)
  })
})

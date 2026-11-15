import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { z } from 'zod'
import { BaseAdapter } from '@/lib/integrations/adapters/base'
import { createPoller, type Poller } from '@/lib/integrations/adapters/polling'
import { ErrorCode, IntegrationError, type IntegrationState } from '@/lib/integrations/types'
import { createDeviceRuntime, type DeviceSnapshot } from '@/lib/integrations/runtime'

// A scripted adapter: `reachable` decides whether connect and each poll succeed.
class FakeAdapter extends BaseAdapter<{ host: string }> {
  readonly id = 'fake'
  readonly name = 'Fake'
  readonly description = undefined
  readonly category = 'other' as const
  readonly configSchema = z.object({ host: z.string() }) as unknown as z.ZodObject<z.ZodRawShape>
  readonly capabilities = { canFetchState: true, canSendCommands: false, canSubscribe: false, pollInterval: 1000 }
  reachable = true
  connects = 0
  disconnects = 0
  private poller: Poller | null = null

  async connect(): Promise<void> {
    this.connects++
    if (!this.reachable) throw new IntegrationError(ErrorCode.CONNECTION_FAILED, 'unreachable', { recoverable: true })
    this.poller = createPoller({ intervalMs: 1000, fetch: () => this.fetchState(), onState: (s) => this.onStateUpdate?.(s) })
    await this.poller.pollNow()
    this.poller.start()
  }
  async disconnect(): Promise<void> {
    this.disconnects++
    this.poller?.stop()
    this.poller = null
  }
  async fetchState(): Promise<IntegrationState> {
    if (!this.reachable) throw new Error('timeout')
    return { online: true, lastUpdated: new Date(), value: 42 }
  }
}

describe('createDeviceRuntime', () => {
  let fake: FakeAdapter
  let seen: DeviceSnapshot[]

  beforeEach(() => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date('2026-11-15T12:00:00Z'))
    fake = new FakeAdapter()
    seen = []
  })
  afterEach(() => vi.useRealTimers())

  const start = () => {
    const runtime = createDeviceRuntime({
      devices: [{ id: 'fake', config: { host: 'x' } }],
      adapters: { fake: () => fake },
      retry: { initialMs: 1000, maxMs: 8000 },
      checkEveryMs: 1000,
      reconnectAfterMs: 60000,
    })
    runtime.subscribe((d) => seen.push(d))
    runtime.start()
    return runtime
  }

  it('connects and keeps the latest state', async () => {
    const runtime = start()
    await vi.advanceTimersByTimeAsync(0)
    const [device] = runtime.snapshot()
    expect(device.status).toBe('connected')
    expect(device.state).toMatchObject({ value: 42 })
    expect(device.lastUpdate).toBe('2026-11-15T12:00:00.000Z')
    expect(seen.at(-1)?.status).toBe('connected')
    runtime.stop()
  })

  it('start is idempotent', async () => {
    const runtime = start()
    runtime.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(fake.connects).toBe(1)
    runtime.stop()
  })

  it('retries a device that is unreachable at start until it comes back, with capped backoff', async () => {
    fake.reachable = false
    const runtime = start()
    await vi.advanceTimersByTimeAsync(0)
    expect(runtime.snapshot()[0]).toMatchObject({ status: 'offline', since: '2026-11-15T12:00:00.000Z' })
    expect(runtime.snapshot()[0].error).toMatch(/unreachable/)

    // 1 s, 2 s, 4 s, 8 s, 8 s, ... never gives up
    await vi.advanceTimersByTimeAsync(60 * 60 * 1000)
    expect(fake.connects).toBeGreaterThan(400)
    expect(runtime.snapshot()[0].since).toBe('2026-11-15T12:00:00.000Z')

    fake.reachable = true
    await vi.advanceTimersByTimeAsync(8000)
    expect(runtime.snapshot()[0].status).toBe('connected')
    runtime.stop()
  })

  it('marks a device offline when its values stop, and online again when they resume', async () => {
    const runtime = start()
    await vi.advanceTimersByTimeAsync(0)
    fake.reachable = false
    await vi.advanceTimersByTimeAsync(31000)
    const offline = runtime.snapshot()[0]
    expect(offline.status).toBe('offline')
    expect(offline.since).toBe('2026-11-15T12:00:00.000Z')
    expect(offline.state).toMatchObject({ value: 42 })

    fake.reachable = true
    await vi.advanceTimersByTimeAsync(1000)
    expect(runtime.snapshot()[0].status).toBe('connected')
    runtime.stop()
  })

  it('reconnects from scratch after a long outage, without giving up', async () => {
    const runtime = start()
    await vi.advanceTimersByTimeAsync(0)
    fake.reachable = false
    await vi.advanceTimersByTimeAsync(10 * 60 * 1000)
    expect(fake.disconnects).toBeGreaterThanOrEqual(1)
    expect(fake.connects).toBeGreaterThan(2)
    fake.reachable = true
    await vi.advanceTimersByTimeAsync(10000)
    expect(runtime.snapshot()[0].status).toBe('connected')
    runtime.stop()
  })

  it('gives typed access to a connected adapter', async () => {
    const runtime = start()
    await vi.advanceTimersByTimeAsync(0)
    expect(runtime.adapter<FakeAdapter>('fake')).toBe(fake)
    expect(runtime.adapter('nope')).toBeNull()
    runtime.stop()
  })

  it('stop disconnects and stops retrying', async () => {
    fake.reachable = false
    const runtime = start()
    await vi.advanceTimersByTimeAsync(0)
    runtime.stop()
    const attempts = fake.connects
    await vi.advanceTimersByTimeAsync(60000)
    expect(fake.connects).toBe(attempts)
  })
})

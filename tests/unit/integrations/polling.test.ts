import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { createPoller } from '@/lib/integrations/adapters/polling'
import { ErrorCode, IntegrationError, type IntegrationState } from '@/lib/integrations/types'

const state = (): IntegrationState => ({ online: true, lastUpdated: new Date() })

describe('createPoller', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('pollNow fetches once and hands the state to onState', async () => {
    const onState = vi.fn()
    const poller = createPoller({ intervalMs: 5000, fetch: async () => state(), onState })
    await poller.pollNow()
    expect(onState).toHaveBeenCalledTimes(1)
    expect(poller.status).toBe('connected')
  })

  it('polls on the interval after start and stops after stop', async () => {
    const fetch = vi.fn(async () => state())
    const poller = createPoller({ intervalMs: 5000, fetch, onState: () => {} })
    poller.start()
    await vi.advanceTimersByTimeAsync(10000)
    expect(fetch).toHaveBeenCalledTimes(2)
    poller.stop()
    await vi.advanceTimersByTimeAsync(10000)
    expect(fetch).toHaveBeenCalledTimes(2)
  })

  it('counts failures, sets lastError only after about a minute of them, and resets on success', async () => {
    let fail = true
    const poller = createPoller({
      intervalMs: 10000,
      fetch: async () => {
        if (fail) throw new IntegrationError(ErrorCode.NETWORK_ERROR, 'timeout', { recoverable: true })
        return state()
      },
      onState: () => {},
    })
    for (let i = 0; i < 5; i++) await poller.pollNow()
    expect(poller.status).toBe('error')
    expect(poller.consecutiveFailures).toBe(5)
    expect(poller.lastError).toBeNull()
    await poller.pollNow()
    expect(poller.lastError?.code).toBe(ErrorCode.NETWORK_ERROR)
    fail = false
    await poller.pollNow()
    expect(poller.consecutiveFailures).toBe(0)
    expect(poller.lastError).toBeNull()
    expect(poller.status).toBe('connected')
  })

  it('wraps non-IntegrationError failures', async () => {
    const poller = createPoller({
      intervalMs: 60000,
      fetch: async () => { throw new Error('boom') },
      onState: () => {},
    })
    await poller.pollNow()
    expect(poller.lastError).toBeInstanceOf(IntegrationError)
  })
})

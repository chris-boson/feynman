import { describe, it, expect, vi } from 'vitest'
import { globalSingleton } from '@/lib/integrations/singleton'

describe('globalSingleton', () => {
  it('returns the same instance for the same key and calls the factory once', () => {
    const factory = vi.fn(() => ({ n: Math.random() }))
    const a = globalSingleton('test:singleton-a', factory)
    const b = globalSingleton('test:singleton-a', factory)
    expect(a).toBe(b)
    expect(factory).toHaveBeenCalledTimes(1)
  })

  it('keeps the manager, registry and event bus shared across module re-evaluation', async () => {
    const first = await import('@/lib/integrations')
    vi.resetModules()
    const second = await import('@/lib/integrations')
    expect(second.IntegrationManager).toBe(first.IntegrationManager)
    expect(second.AdapterRegistry).toBe(first.AdapterRegistry)
    expect(second.IntegrationEventBus).toBe(first.IntegrationEventBus)
  })
})

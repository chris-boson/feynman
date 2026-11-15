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

  it('keeps one device runtime across module re-evaluation (instrumentation vs. route bundles)', async () => {
    const first = await import('@/lib/integrations/server')
    vi.resetModules()
    const second = await import('@/lib/integrations/server')
    expect(second.getHome()).toBe(first.getHome())
    expect(first.getHome().configError).toMatch(/No config/)
  })
})

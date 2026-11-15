import { describe, it, expect, vi, beforeEach } from 'vitest'
import { IntegrationManager } from '@/lib/integrations/manager'
import { AdapterRegistry } from '@/lib/integrations/registry'

describe('startIntegrations', () => {
  beforeEach(() => {
    IntegrationManager.clear()
    AdapterRegistry.clear()
    vi.resetModules()
  })

  it('registers the built-in adapters and initializes the manager', async () => {
    const spy = vi.spyOn(IntegrationManager, 'initialize').mockResolvedValue()
    const { startIntegrations } = await import('@/lib/integrations/bootstrap')
    await startIntegrations()
    expect(AdapterRegistry.has('kostal')).toBe(true)
    expect(spy).toHaveBeenCalledTimes(1)
    spy.mockRestore()
  })

  it('survives the adapter module being evaluated twice (hot reload)', async () => {
    await import('@/lib/integrations/adapters')
    vi.resetModules()
    await expect(import('@/lib/integrations/adapters')).resolves.toBeDefined()
  })
})

import { describe, it, expect, beforeEach } from 'vitest'
import { existsSync, readFileSync } from 'fs'
import { resolve } from 'path'
import { IntegrationManager } from '@/lib/integrations/manager'
import { AdapterRegistry } from '@/lib/integrations/registry'
import { MockAdapter } from '@/lib/integrations/adapters/mock'

describe('test storage isolation', () => {
  beforeEach(() => {
    IntegrationManager.clear()
    AdapterRegistry.clear()
    AdapterRegistry.register(new MockAdapter())
  })

  it('points INTEGRATION_STORAGE_PATH away from the real .data directory', () => {
    const path = process.env.INTEGRATION_STORAGE_PATH
    expect(path).toBeTruthy()
    expect(resolve(path!).startsWith(resolve('.data'))).toBe(false)
  })

  it('writes instances created through the manager to the isolated file', () => {
    const path = process.env.INTEGRATION_STORAGE_PATH!
    const before = existsSync(path) ? readFileSync(path, 'utf8') : ''

    const instance = IntegrationManager.createInstance('mock', 'Isolation check', {
      host: 'http://localhost:3000',
      apiKey: 'test-key',
    })

    const after = readFileSync(path, 'utf8')
    expect(after).not.toBe(before)
    expect(after).toContain(instance.id)
  })
})

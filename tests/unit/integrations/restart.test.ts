import { mkdtempSync, rmSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { IntegrationManager } from '@/lib/integrations/manager'
import { getIntegrationManager } from '@/lib/integrations/runtime'

const config = { host: 'http://device.local', apiKey: 'test-key' }

describe('integrations after a server restart', () => {
  let dir: string

  const restart = () => {
    IntegrationManager.clear()
    return getIntegrationManager()
  }

  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), 'feynman-'))
    vi.stubEnv('INTEGRATION_STORAGE_PATH', join(dir, 'integrations.json'))
    IntegrationManager.clear()
  })

  afterEach(() => {
    IntegrationManager.clear()
    vi.unstubAllEnvs()
    rmSync(dir, { recursive: true, force: true })
  })

  it('reconnects an integration that was connected', async () => {
    const manager = await getIntegrationManager()
    const { id } = manager.createInstance('mock', 'Mock', config)
    await manager.connect(id)

    const restarted = await restart()

    await vi.waitFor(() =>
      expect(restarted.getInstanceOrThrow(id).status).toBe('connected')
    )
  })

  it('leaves an integration disconnected if the user disconnected it', async () => {
    const manager = await getIntegrationManager()
    const { id } = manager.createInstance('mock', 'Mock', config)
    await manager.connect(id)
    await manager.disconnect(id)

    const restarted = await restart()

    expect(restarted.getInstanceOrThrow(id).status).toBe('disconnected')
  })
})

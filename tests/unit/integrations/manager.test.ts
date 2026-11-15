import { describe, it, expect, beforeEach } from 'vitest'
import { IntegrationManager } from '@/lib/integrations/manager'
import { AdapterRegistry } from '@/lib/integrations/registry'
import { MockAdapter } from '@/lib/integrations/adapters/mock'
import { IntegrationStorage } from '@/lib/integrations/storage'
import { ErrorCode, IntegrationError, type IntegrationState } from '@/lib/integrations/types'

describe('IntegrationManager', () => {
  beforeEach(() => {
    // Clear manager and registry before each test
    IntegrationManager.clear()
    AdapterRegistry.clear()

    // Register mock adapter
    AdapterRegistry.register(new MockAdapter())
  })

  // T030: Unit test for IntegrationManager connection lifecycle
  describe('connection lifecycle', () => {
    it('creates an integration instance', () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      expect(instance.id).toBeDefined()
      expect(instance.adapterId).toBe('mock')
      expect(instance.displayName).toBe('Test Instance')
      expect(instance.status).toBe('disconnected')
    })

    it('connects to an integration', async () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      const connected = await IntegrationManager.connect(instance.id)

      expect(connected.status).toBe('connected')
      expect(connected.lastConnected).not.toBeNull()
    })

    it('disconnects from an integration', async () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      await IntegrationManager.connect(instance.id)
      const disconnected = await IntegrationManager.disconnect(instance.id)

      expect(disconnected.status).toBe('disconnected')
    })

    it('throws error when connecting to already connected integration', async () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      await IntegrationManager.connect(instance.id)

      await expect(IntegrationManager.connect(instance.id)).rejects.toThrow(
        IntegrationError
      )
    })

    it('handles connection failure gracefully', async () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        {
          host: 'http://localhost:3000',
          apiKey: 'test-key',
          simulateErrors: true,
        }
      )

      await expect(IntegrationManager.connect(instance.id)).rejects.toThrow(
        IntegrationError
      )

      const updated = IntegrationManager.getInstanceOrThrow(instance.id)
      expect(updated.status).toBe('error')
      expect(updated.lastError).not.toBeNull()
    })

    it('lists all integration instances', () => {
      IntegrationManager.createInstance('mock', 'Instance 1', {
        host: 'http://localhost:3000',
        apiKey: 'key1',
      })
      IntegrationManager.createInstance('mock', 'Instance 2', {
        host: 'http://localhost:3001',
        apiKey: 'key2',
      })

      const instances = IntegrationManager.listInstances()
      expect(instances).toHaveLength(2)
    })

    it('deletes an integration instance', async () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      await IntegrationManager.connect(instance.id)
      await IntegrationManager.deleteInstance(instance.id)

      expect(IntegrationManager.getInstance(instance.id)).toBeUndefined()
    })

    it('fetches state from connected integration', async () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      await IntegrationManager.connect(instance.id)
      const state = await IntegrationManager.fetchState(instance.id)

      expect(state.online).toBe(true)
      expect(state.lastUpdated).toBeInstanceOf(Date)
    })

    it('throws error when fetching state from disconnected integration', async () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      await expect(
        IntegrationManager.fetchState(instance.id)
      ).rejects.toThrow(IntegrationError)
    })
  })

  // T031: Unit test for config validation against Zod schema
  describe('config validation', () => {
    it('validates configuration on instance creation', () => {
      expect(() =>
        IntegrationManager.createInstance('mock', 'Test', {
          host: 'http://localhost:3000',
          apiKey: 'test-key',
        })
      ).not.toThrow()
    })

    it('throws error for invalid URL in config', () => {
      expect(() =>
        IntegrationManager.createInstance('mock', 'Test', {
          host: 'not-a-valid-url',
          apiKey: 'test-key',
        })
      ).toThrow(IntegrationError)
    })

    it('throws error for missing required field', () => {
      expect(() =>
        IntegrationManager.createInstance('mock', 'Test', {
          host: 'http://localhost:3000',
          // missing apiKey
        })
      ).toThrow(IntegrationError)
    })

    it('provides clear error message for validation failures', () => {
      try {
        IntegrationManager.createInstance('mock', 'Test', {
          host: 'invalid',
          apiKey: '',
        })
        expect.fail('Should have thrown')
      } catch (error) {
        expect(error).toBeInstanceOf(IntegrationError)
        const integrationError = error as IntegrationError
        expect(integrationError.code).toBe(ErrorCode.INVALID_CONFIG)
        expect(integrationError.message).toContain('validation failed')
      }
    })

    it('validates configuration on instance update', () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      expect(() =>
        IntegrationManager.updateInstance(instance.id, {
          config: { host: 'invalid-url', apiKey: 'key' },
        })
      ).toThrow(IntegrationError)
    })

    it('sanitizes sensitive config fields for client', () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'super-secret-key' }
      )

      // apiKey should be sanitized in the returned instance
      expect(instance.config.apiKey).toBe('[CONFIGURED]')
      expect(instance.config.host).toBe('http://localhost:3000')
    })
  })

  // Additional tests for sendCommand (US4)
  describe('sendCommand', () => {
    it('sends command to connected integration', async () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      await IntegrationManager.connect(instance.id)
      const result = await IntegrationManager.sendCommand(
        instance.id,
        'setPower',
        { value: 1000 }
      )

      expect(result.success).toBe(true)
      expect(result.commandId).toBeDefined()
    })

    it('throws error when sending command to disconnected integration', async () => {
      const instance = IntegrationManager.createInstance(
        'mock',
        'Test Instance',
        { host: 'http://localhost:3000', apiKey: 'test-key' }
      )

      await expect(
        IntegrationManager.sendCommand(instance.id, 'setPower', { value: 1000 })
      ).rejects.toThrow(IntegrationError)
    })
  })

  describe('adapter-driven polling', () => {
    class PollingMockAdapter extends MockAdapter {
      override async connect(config: Parameters<MockAdapter['connect']>[0]): Promise<void> {
        await super.connect(config)
        // Adapters that poll push their first state from inside connect().
        this.onStateUpdate?.({ online: true, lastUpdated: new Date(), marker: 'first-poll' } as IntegrationState)
      }
    }

    it('receives states pushed during connect through the typed onStateUpdate hook', async () => {
      AdapterRegistry.clear()
      AdapterRegistry.register(new PollingMockAdapter())
      const instance = IntegrationManager.createInstance('mock', 'Polling', {
        host: 'http://localhost:3000',
        apiKey: 'test-key',
      })
      await IntegrationManager.connect(instance.id)
      const stored = IntegrationManager.getInstance(instance.id)
      expect((stored?.currentState as unknown as { marker?: string })?.marker).toBe('first-poll')
    })
  })

  describe('getConnectedAdapter', () => {
    it('returns the adapter of a connected instance and null otherwise', async () => {
      expect(IntegrationManager.getConnectedAdapter('mock')).toBeNull()
      const instance = IntegrationManager.createInstance('mock', 'A', {
        host: 'http://localhost:3000',
        apiKey: 'test-key',
      })
      expect(IntegrationManager.getConnectedAdapter('mock')).toBeNull()
      await IntegrationManager.connect(instance.id)
      expect(IntegrationManager.getConnectedAdapter('mock')).toBeInstanceOf(MockAdapter)
    })
  })

  describe('restore flag', () => {
    it('persists wasConnected after connect and clears it after an explicit disconnect', async () => {
      const instance = IntegrationManager.createInstance('mock', 'Persisted', {
        host: 'http://localhost:3000',
        apiKey: 'test-key',
      })
      expect(IntegrationStorage.load(instance.id)?.wasConnected).toBe(false)
      await IntegrationManager.connect(instance.id)
      expect(IntegrationStorage.load(instance.id)?.wasConnected).toBe(true)
      await IntegrationManager.disconnect(instance.id)
      expect(IntegrationStorage.load(instance.id)?.wasConnected).toBe(false)
    })
  })
})

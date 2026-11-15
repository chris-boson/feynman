import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { IntegrationStorage } from '@/lib/integrations/storage'
import { IntegrationInstance } from '@/lib/integrations/types'
import { existsSync, unlinkSync, mkdirSync } from 'fs'
import { dirname } from 'path'

describe('IntegrationStorage', () => {
  const testStoragePath = process.env.INTEGRATION_STORAGE_PATH!.replace(/integrations\.json$/, 'storage-test.json')

  beforeEach(() => {
    // Set test storage path
    vi.stubEnv('INTEGRATION_STORAGE_PATH', testStoragePath)

    // Ensure test directory exists
    const dir = dirname(testStoragePath)
    if (!existsSync(dir)) {
      mkdirSync(dir, { recursive: true })
    }

    // Clear any existing test data
    IntegrationStorage.clear()
  })

  afterEach(() => {
    // Clean up test file
    if (existsSync(testStoragePath)) {
      unlinkSync(testStoragePath)
    }
    vi.unstubAllEnvs()
  })

  // T055: Unit test for IntegrationStorage encrypt/decrypt operations
  describe('encrypt/decrypt operations', () => {
    it('saves and loads configuration with encrypted sensitive fields', () => {
      const instance: IntegrationInstance = {
        id: 'test-instance-1',
        adapterId: 'mock',
        displayName: 'Test Instance',
        config: {}, // sanitized config
        status: 'connected',
        lastConnected: new Date(),
        lastError: null,
        createdAt: new Date(),
        updatedAt: new Date(),
      }

      const fullConfig = {
        host: 'http://localhost:3000',
        apiKey: 'super-secret-api-key',
        port: 8080,
      }

      const sensitiveFields = new Set(['apiKey'])

      IntegrationStorage.save(instance, fullConfig, sensitiveFields)

      const loaded = IntegrationStorage.load('test-instance-1')

      expect(loaded).not.toBeNull()
      expect(loaded!.config.host).toBe('http://localhost:3000')
      expect(loaded!.config.port).toBe(8080)
      // Decrypted sensitive field should match original
      expect(loaded!.config.apiKey).toBe('super-secret-api-key')
    })

    it('encrypts multiple sensitive fields', () => {
      const instance: IntegrationInstance = {
        id: 'test-instance-2',
        adapterId: 'mock',
        displayName: 'Test Instance',
        config: {},
        status: 'connected',
        lastConnected: new Date(),
        lastError: null,
        createdAt: new Date(),
        updatedAt: new Date(),
      }

      const fullConfig = {
        host: 'http://localhost:3000',
        apiKey: 'secret-key-123',
        password: 'my-password',
        token: 'bearer-token-xyz',
      }

      const sensitiveFields = new Set(['apiKey', 'password', 'token'])

      IntegrationStorage.save(instance, fullConfig, sensitiveFields)

      const loaded = IntegrationStorage.load('test-instance-2')

      expect(loaded!.config.apiKey).toBe('secret-key-123')
      expect(loaded!.config.password).toBe('my-password')
      expect(loaded!.config.token).toBe('bearer-token-xyz')
    })

    it('leaves non-sensitive fields unencrypted', () => {
      const instance: IntegrationInstance = {
        id: 'test-instance-3',
        adapterId: 'mock',
        displayName: 'Test Instance',
        config: {},
        status: 'disconnected',
        lastConnected: null,
        lastError: null,
        createdAt: new Date(),
        updatedAt: new Date(),
      }

      const fullConfig = {
        host: 'http://localhost:3000',
        port: 8080,
        enabled: true,
      }

      IntegrationStorage.save(instance, fullConfig, new Set())

      const loaded = IntegrationStorage.load('test-instance-3')

      expect(loaded!.config.host).toBe('http://localhost:3000')
      expect(loaded!.config.port).toBe(8080)
      expect(loaded!.config.enabled).toBe(true)
    })

    it('handles empty config', () => {
      const instance: IntegrationInstance = {
        id: 'test-instance-4',
        adapterId: 'mock',
        displayName: 'Empty Config',
        config: {},
        status: 'disconnected',
        lastConnected: null,
        lastError: null,
        createdAt: new Date(),
        updatedAt: new Date(),
      }

      IntegrationStorage.save(instance, {}, new Set())

      const loaded = IntegrationStorage.load('test-instance-4')

      expect(loaded).not.toBeNull()
      expect(loaded!.config).toEqual({})
    })
  })

  // T056: Unit test for loadAllConfigs and auto-reconnect
  describe('loadAllConfigs and auto-reconnect', () => {
    it('loads all stored configurations', () => {
      const instance1: IntegrationInstance = {
        id: 'instance-1',
        adapterId: 'mock',
        displayName: 'Instance 1',
        config: {},
        status: 'connected',
        lastConnected: new Date(),
        lastError: null,
        createdAt: new Date('2024-01-01'),
        updatedAt: new Date('2024-01-02'),
      }

      const instance2: IntegrationInstance = {
        id: 'instance-2',
        adapterId: 'mock',
        displayName: 'Instance 2',
        config: {},
        status: 'disconnected',
        lastConnected: null,
        lastError: null,
        createdAt: new Date('2024-01-03'),
        updatedAt: new Date('2024-01-04'),
      }

      IntegrationStorage.save(
        instance1,
        { host: 'http://host1.local' },
        new Set()
      )
      IntegrationStorage.save(
        instance2,
        { host: 'http://host2.local' },
        new Set()
      )

      const all = IntegrationStorage.loadAll()

      expect(all).toHaveLength(2)
      expect(all.find((c) => c.id === 'instance-1')).toBeDefined()
      expect(all.find((c) => c.id === 'instance-2')).toBeDefined()
    })

    it('preserves wasConnected flag for auto-reconnect', () => {
      const connectedInstance: IntegrationInstance = {
        id: 'connected-instance',
        adapterId: 'mock',
        displayName: 'Connected',
        config: {},
        status: 'connected', // Was connected
        lastConnected: new Date(),
        lastError: null,
        createdAt: new Date(),
        updatedAt: new Date(),
      }

      const disconnectedInstance: IntegrationInstance = {
        id: 'disconnected-instance',
        adapterId: 'mock',
        displayName: 'Disconnected',
        config: {},
        status: 'disconnected', // Was not connected
        lastConnected: null,
        lastError: null,
        createdAt: new Date(),
        updatedAt: new Date(),
      }

      IntegrationStorage.save(
        connectedInstance,
        { host: 'http://connected.local' },
        new Set()
      )
      IntegrationStorage.save(
        disconnectedInstance,
        { host: 'http://disconnected.local' },
        new Set()
      )

      const all = IntegrationStorage.loadAll()

      const connected = all.find((c) => c.id === 'connected-instance')
      const disconnected = all.find((c) => c.id === 'disconnected-instance')

      expect(connected!.wasConnected).toBe(true)
      expect(disconnected!.wasConnected).toBe(false)
    })

    it('returns empty array when no configs stored', () => {
      const all = IntegrationStorage.loadAll()
      expect(all).toEqual([])
    })

    it('preserves timestamps correctly', () => {
      const createdAt = new Date('2024-06-15T10:30:00Z')
      const updatedAt = new Date('2024-06-16T14:45:00Z')

      const instance: IntegrationInstance = {
        id: 'timestamp-test',
        adapterId: 'mock',
        displayName: 'Timestamp Test',
        config: {},
        status: 'disconnected',
        lastConnected: null,
        lastError: null,
        createdAt,
        updatedAt,
      }

      IntegrationStorage.save(instance, {}, new Set())

      const loaded = IntegrationStorage.loadAll()[0]

      expect(loaded.createdAt.toISOString()).toBe(createdAt.toISOString())
      expect(loaded.updatedAt.toISOString()).toBe(updatedAt.toISOString())
    })
  })

  describe('delete operation', () => {
    it('deletes a stored configuration', () => {
      const instance: IntegrationInstance = {
        id: 'to-delete',
        adapterId: 'mock',
        displayName: 'To Delete',
        config: {},
        status: 'disconnected',
        lastConnected: null,
        lastError: null,
        createdAt: new Date(),
        updatedAt: new Date(),
      }

      IntegrationStorage.save(instance, { host: 'http://delete.me' }, new Set())

      expect(IntegrationStorage.load('to-delete')).not.toBeNull()

      IntegrationStorage.delete('to-delete')

      expect(IntegrationStorage.load('to-delete')).toBeNull()
    })

    it('handles deleting non-existent config gracefully', () => {
      expect(() => IntegrationStorage.delete('nonexistent')).not.toThrow()
    })
  })

  describe('update operation', () => {
    it('updates existing configuration', () => {
      const instance: IntegrationInstance = {
        id: 'update-test',
        adapterId: 'mock',
        displayName: 'Original Name',
        config: {},
        status: 'disconnected',
        lastConnected: null,
        lastError: null,
        createdAt: new Date(),
        updatedAt: new Date(),
      }

      IntegrationStorage.save(
        instance,
        { host: 'http://original.local' },
        new Set()
      )

      // Update with new values
      const updatedInstance: IntegrationInstance = {
        ...instance,
        displayName: 'Updated Name',
        updatedAt: new Date(),
      }

      IntegrationStorage.save(
        updatedInstance,
        { host: 'http://updated.local' },
        new Set()
      )

      const loaded = IntegrationStorage.load('update-test')

      expect(loaded!.config.host).toBe('http://updated.local')

      // Should still only have one entry
      const all = IntegrationStorage.loadAll()
      expect(all).toHaveLength(1)
    })
  })
})

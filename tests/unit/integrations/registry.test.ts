import { describe, it, expect, beforeEach } from 'vitest'
import { AdapterRegistry } from '@/lib/integrations/registry'
import { MockAdapter } from '@/lib/integrations/adapters/mock'
import { ErrorCode, IntegrationError } from '@/lib/integrations/types'

describe('AdapterRegistry', () => {
  beforeEach(() => {
    // Clear registry before each test
    AdapterRegistry.clear()
  })

  // T017: Unit test for AdapterRegistry register/get/list operations
  describe('register/get/list operations', () => {
    it('registers a new adapter', () => {
      const adapter = new MockAdapter()
      AdapterRegistry.register(adapter)

      expect(AdapterRegistry.has('mock')).toBe(true)
      expect(AdapterRegistry.count()).toBe(1)
    })

    it('retrieves a registered adapter by ID', () => {
      const adapter = new MockAdapter()
      AdapterRegistry.register(adapter)

      const retrieved = AdapterRegistry.get('mock')
      expect(retrieved).toBe(adapter)
    })

    it('returns undefined for unregistered adapter ID', () => {
      const retrieved = AdapterRegistry.get('nonexistent')
      expect(retrieved).toBeUndefined()
    })

    it('getOrThrow returns the adapter if registered', () => {
      const adapter = new MockAdapter()
      AdapterRegistry.register(adapter)

      const retrieved = AdapterRegistry.getOrThrow('mock')
      expect(retrieved).toBe(adapter)
    })

    it('getOrThrow throws IntegrationError if not found', () => {
      expect(() => AdapterRegistry.getOrThrow('nonexistent')).toThrow(
        IntegrationError
      )

      try {
        AdapterRegistry.getOrThrow('nonexistent')
      } catch (error) {
        expect(error).toBeInstanceOf(IntegrationError)
        expect((error as IntegrationError).code).toBe(ErrorCode.ADAPTER_NOT_FOUND)
      }
    })

    it('lists all registered adapters', () => {
      const adapter = new MockAdapter()
      AdapterRegistry.register(adapter)

      const list = AdapterRegistry.list()
      expect(list).toHaveLength(1)
      expect(list[0].id).toBe('mock')
      expect(list[0].name).toBe('Mock Adapter')
      expect(list[0].category).toBe('other')
    })

    it('list returns adapter metadata without implementation', () => {
      const adapter = new MockAdapter()
      AdapterRegistry.register(adapter)

      const list = AdapterRegistry.list()
      const metadata = list[0]

      expect(metadata).toHaveProperty('id')
      expect(metadata).toHaveProperty('name')
      expect(metadata).toHaveProperty('description')
      expect(metadata).toHaveProperty('category')
      expect(metadata).toHaveProperty('configSchema')
      expect(metadata).toHaveProperty('capabilities')
      // Should not include internal methods
      expect(metadata).not.toHaveProperty('connect')
      expect(metadata).not.toHaveProperty('disconnect')
    })

    it('listIds returns all registered adapter IDs', () => {
      const adapter = new MockAdapter()
      AdapterRegistry.register(adapter)

      const ids = AdapterRegistry.listIds()
      expect(ids).toEqual(['mock'])
    })

    it('count returns the number of registered adapters', () => {
      expect(AdapterRegistry.count()).toBe(0)

      AdapterRegistry.register(new MockAdapter())
      expect(AdapterRegistry.count()).toBe(1)
    })

    it('clear removes all registered adapters', () => {
      AdapterRegistry.register(new MockAdapter())
      expect(AdapterRegistry.count()).toBe(1)

      AdapterRegistry.clear()
      expect(AdapterRegistry.count()).toBe(0)
    })
  })

  // T018: Unit test for duplicate ID rejection
  describe('duplicate ID rejection', () => {
    it('throws error when registering adapter with duplicate ID', () => {
      const adapter1 = new MockAdapter()
      AdapterRegistry.register(adapter1)

      const adapter2 = new MockAdapter()

      expect(() => AdapterRegistry.register(adapter2)).toThrow(IntegrationError)
    })

    it('includes helpful error message for duplicate registration', () => {
      AdapterRegistry.register(new MockAdapter())

      try {
        AdapterRegistry.register(new MockAdapter())
        expect.fail('Should have thrown')
      } catch (error) {
        expect(error).toBeInstanceOf(IntegrationError)
        const integrationError = error as IntegrationError
        expect(integrationError.code).toBe(ErrorCode.INTERNAL_ERROR)
        expect(integrationError.message).toContain('mock')
        expect(integrationError.message).toContain('already registered')
      }
    })

    it('allows registering different adapters', () => {
      class AnotherAdapter extends MockAdapter {
        override readonly id: string = 'another'
        override readonly name: string = 'Another Adapter'
      }

      AdapterRegistry.register(new MockAdapter())
      AdapterRegistry.register(new AnotherAdapter())

      expect(AdapterRegistry.count()).toBe(2)
      expect(AdapterRegistry.has('mock')).toBe(true)
      expect(AdapterRegistry.has('another')).toBe(true)
    })
  })
})

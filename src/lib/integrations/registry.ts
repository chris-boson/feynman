import { BaseAdapter } from './adapters/base'
import { ErrorCode, IntegrationAdapter, IntegrationError } from './types'
import { globalSingleton } from './singleton'

/**
 * Registry for managing integration adapters.
 *
 * Adapters must be registered before they can be used to create
 * integration instances. The registry enforces unique adapter IDs.
 */
class AdapterRegistryClass {
  private adapters = new Map<string, BaseAdapter>()

  /**
   * Register a new adapter.
   * @throws IntegrationError if adapter with same ID is already registered
   */
  register(adapter: BaseAdapter): void {
    if (this.adapters.has(adapter.id)) {
      throw new IntegrationError(
        ErrorCode.INTERNAL_ERROR,
        `Adapter with ID "${adapter.id}" is already registered. Each adapter must have a unique ID.`,
        { details: { existingAdapter: adapter.id }, recoverable: false }
      )
    }

    this.adapters.set(adapter.id, adapter)
  }

  /**
   * Get an adapter by ID.
   * @returns The adapter or undefined if not found
   */
  get(id: string): BaseAdapter | undefined {
    return this.adapters.get(id)
  }

  /**
   * Get an adapter by ID, throwing if not found.
   * @throws IntegrationError if adapter is not registered
   */
  getOrThrow(id: string): BaseAdapter {
    const adapter = this.adapters.get(id)
    if (!adapter) {
      throw new IntegrationError(
        ErrorCode.ADAPTER_NOT_FOUND,
        `Adapter "${id}" is not registered. Available adapters: ${this.listIds().join(', ') || 'none'}`,
        { details: { requestedId: id, availableIds: this.listIds() }, recoverable: false }
      )
    }
    return adapter
  }

  /**
   * List all registered adapters.
   * @returns Array of adapter metadata (without implementation details)
   */
  list(): IntegrationAdapter[] {
    return Array.from(this.adapters.values()).map((adapter) => ({
      id: adapter.id,
      name: adapter.name,
      description: adapter.description,
      category: adapter.category,
      configSchema: adapter.getConfigurationSchema(),
      capabilities: adapter.capabilities,
    }))
  }

  /**
   * List all registered adapter IDs.
   */
  listIds(): string[] {
    return Array.from(this.adapters.keys())
  }

  /**
   * Check if an adapter is registered.
   */
  has(id: string): boolean {
    return this.adapters.has(id)
  }

  /**
   * Get the count of registered adapters.
   */
  count(): number {
    return this.adapters.size
  }

  /**
   * Clear all registered adapters.
   * Primarily for testing purposes.
   */
  clear(): void {
    this.adapters.clear()
  }
}

/**
 * Singleton adapter registry instance.
 * Use this to register and retrieve adapters.
 */
export const AdapterRegistry = globalSingleton('adapterRegistry', () => new AdapterRegistryClass())

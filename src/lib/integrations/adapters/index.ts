import { AdapterRegistry } from '../registry'
import { MockAdapter } from './mock'
import { KostalAdapter } from './kostal'

// Export adapter classes
export { BaseAdapter } from './base'
export { MockAdapter } from './mock'
export { KostalAdapter } from './kostal'

// Register all built-in adapters
const mockAdapter = new MockAdapter()
const kostalAdapter = new KostalAdapter()
AdapterRegistry.register(mockAdapter)
AdapterRegistry.register(kostalAdapter)

/**
 * List of all registered adapter instances.
 * Useful for programmatic access to adapter objects.
 */
export const adapters = [mockAdapter, kostalAdapter]

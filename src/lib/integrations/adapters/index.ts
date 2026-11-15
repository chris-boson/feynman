import { AdapterRegistry } from '../registry'
import { MockAdapter } from './mock'
import { KostalAdapter } from './kostal'
import { MyPvAdapter } from './mypv'

// Export adapter classes
export { BaseAdapter } from './base'
export { MockAdapter } from './mock'
export { KostalAdapter } from './kostal'
export { MyPvAdapter } from './mypv'

// Register all built-in adapters
const mockAdapter = new MockAdapter()
const kostalAdapter = new KostalAdapter()
const myPvAdapter = new MyPvAdapter()
// The registry outlives this module on hot reload, so registration must be idempotent.
for (const adapter of [mockAdapter, kostalAdapter, myPvAdapter]) {
  if (!AdapterRegistry.has(adapter.id)) AdapterRegistry.register(adapter)
}

/**
 * List of all registered adapter instances.
 * Useful for programmatic access to adapter objects.
 */
export const adapters = [mockAdapter, kostalAdapter, myPvAdapter]

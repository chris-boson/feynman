import { IntegrationManager } from './manager'
// Import to trigger adapter registration
import './adapters'

/**
 * Route handlers must use this instead of IntegrationManager directly, so that
 * integrations saved before a server restart are restored before first use.
 */
export async function getIntegrationManager(): Promise<
  typeof IntegrationManager
> {
  await IntegrationManager.initialize()
  return IntegrationManager
}

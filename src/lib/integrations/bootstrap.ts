import './adapters'
import { IntegrationManager } from './manager'

export async function startIntegrations(): Promise<void> {
  await IntegrationManager.initialize()
}

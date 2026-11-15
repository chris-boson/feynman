import type { DeviceSnapshot } from '@/lib/integrations/runtime'

export type IntegrationViewStatus = 'loading' | 'missing' | 'connected' | 'connecting' | 'disconnected' | 'error'

export interface IntegrationView<T> {
  state: T | null
  status: IntegrationViewStatus
  stale: boolean
  error: string | null
  instanceId: string | null
}

export function deviceView<T>(device: DeviceSnapshot | undefined, loaded: boolean): IntegrationView<T> {
  if (!device) return { state: null, status: loaded ? 'missing' : 'loading', stale: false, error: null, instanceId: null }
  return {
    state: device.state as T | null,
    status: device.status === 'offline' ? 'error' : device.status,
    stale: device.status === 'offline',
    error: device.error,
    instanceId: device.id,
  }
}

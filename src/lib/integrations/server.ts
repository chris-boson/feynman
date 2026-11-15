import { loadConfig } from '../config'
import { defaultSettings, type OwnerSettings } from '../settings'
import { ADAPTERS } from './adapters'
import { createDeviceRuntime, type DeviceRuntime } from './runtime'
import { globalSingleton } from './singleton'

export interface Home {
  runtime: DeviceRuntime
  settings: OwnerSettings
  configError: string | null
}

// instrumentation.ts and the route handlers get separate module instances under `next dev --turbo`,
// so the one running runtime lives on globalThis. Code changes here need a dev-server restart.
export function getHome(): Home {
  return globalSingleton('home', () => {
    try {
      const { devices, settings } = loadConfig()
      return { runtime: createDeviceRuntime({ devices, adapters: ADAPTERS }), settings, configError: null }
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err)
      console.error(`[feynman] ${message}`)
      return { runtime: createDeviceRuntime({ devices: [], adapters: ADAPTERS }), settings: defaultSettings(), configError: message }
    }
  })
}

export function startHome(): void {
  const home = getHome()
  home.runtime.start()
  console.log(`[feynman] devices started: ${home.runtime.snapshot().map((d) => d.id).join(', ') || 'none'}`)
}

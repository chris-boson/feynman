import { loadConfig } from '../config'
import { defaultSettings, type OwnerSettings } from '../settings'
import { createBackfill, type Backfill } from '../energy/backfill'
import { createDayStore, type DayStore } from '../energy/day-store'
import { createHistoryService } from '../energy/history-service'
import { createLogQueue, type LogQueue } from '../energy/log-queue'
import { ADAPTERS } from './adapters'
import type { KostalAdapter } from './adapters/kostal'
import { createDeviceRuntime, type DeviceRuntime } from './runtime'
import { globalSingleton } from './singleton'

export interface Home {
  runtime: DeviceRuntime
  settings: OwnerSettings
  configError: string | null
  store: DayStore
  queue: LogQueue
  backfill: Backfill
  history(): ReturnType<typeof createHistoryService>
}

function build(): Home {
  let runtime: DeviceRuntime
  let settings: OwnerSettings
  let configError: string | null = null
  try {
    const config = loadConfig()
    runtime = createDeviceRuntime({ devices: config.devices, adapters: ADAPTERS })
    settings = config.settings
  } catch (err) {
    configError = err instanceof Error ? err.message : String(err)
    console.error(`[feynman] ${configError}`)
    runtime = createDeviceRuntime({ devices: [], adapters: ADAPTERS })
    settings = defaultSettings()
  }

  const store = createDayStore()
  const recent = new Map()
  const queue = createLogQueue()
  const inverter = () =>
    runtime.snapshot().some((d) => d.id === 'kostal' && d.status === 'connected')
      ? runtime.adapter<KostalAdapter>('kostal')
      : null

  const backfill = createBackfill({
    store,
    fetchRange: (begin, end) => {
      const adapter = inverter()
      if (!adapter) return Promise.reject(new Error('Inverter is not connected'))
      return queue.run(() => adapter.fetchLogRange(begin, end), 'background')
    },
    isReady: () => inverter() !== null,
    now: () => new Date(),
    settings,
  })

  return {
    runtime,
    settings,
    configError,
    store,
    queue,
    backfill,
    history() {
      const adapter = inverter()
      return createHistoryService({
        store,
        queue,
        fetchLogRange: adapter ? (b, e) => adapter.fetchLogRange(b, e) : null,
        settings,
        now: () => new Date(),
        recent,
      })
    },
  }
}

// instrumentation.ts and the route handlers get separate module instances under `next dev --turbo`,
// so the one running runtime lives on globalThis. Code changes here need a dev-server restart.
export function getHome(): Home {
  return globalSingleton('home', build)
}

export function startHome(): void {
  const home = getHome()
  home.runtime.start()
  home.backfill.start()
  console.log(`[feynman] devices started: ${home.runtime.snapshot().map((d) => d.id).join(', ') || 'none'}`)
}

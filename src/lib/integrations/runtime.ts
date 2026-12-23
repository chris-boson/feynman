import type { BaseAdapter } from './adapters/base'
import type { AdapterFactories } from './adapters'
import type { IntegrationState } from './types'
import type { DeviceConfig } from '../config'

export type DeviceStatus = 'connecting' | 'connected' | 'offline'

export interface DeviceSnapshot {
  id: string
  name: string
  status: DeviceStatus
  state: IntegrationState | null
  /** ISO time of the last state received. */
  lastUpdate: string | null
  /** ISO time the current status began. */
  since: string
  error: string | null
}

export interface RuntimeOptions {
  devices: DeviceConfig[]
  adapters: AdapterFactories
  retry?: { initialMs: number; maxMs: number }
  checkEveryMs?: number
  /** After this long offline the adapter is torn down and connected afresh. */
  reconnectAfterMs?: number
}

export interface DeviceRuntime {
  start(): void
  stop(): void
  snapshot(): DeviceSnapshot[]
  subscribe(listener: (device: DeviceSnapshot) => void): () => void
  adapter<T extends BaseAdapter<unknown>>(id: string): T | null
}

// Pollers only report success, so silence is the only offline signal: three missed polls, at least 30 s.
const MIN_STALE_MS = 30000

interface Entry {
  snap: DeviceSnapshot
  adapter: BaseAdapter<unknown>
  config: unknown
  staleAfterMs: number
  connected: boolean
  retryTimer: ReturnType<typeof setTimeout> | null
  generation: number
}

export function createDeviceRuntime({
  devices,
  adapters,
  retry = { initialMs: 5000, maxMs: 60000 },
  checkEveryMs = 5000,
  reconnectAfterMs = 120000,
}: RuntimeOptions): DeviceRuntime {
  const listeners = new Set<(device: DeviceSnapshot) => void>()
  const entries = new Map<string, Entry>()
  let watchdog: ReturnType<typeof setInterval> | null = null
  let running = false

  const iso = () => new Date().toISOString()
  const emit = (e: Entry) => {
    const copy = { ...e.snap }
    listeners.forEach((l) => l(copy))
  }
  const setStatus = (e: Entry, status: DeviceStatus, error: string | null = e.snap.error) => {
    const changed = e.snap.status !== status
    if (changed) e.snap = { ...e.snap, status, since: iso() }
    e.snap = { ...e.snap, error }
    if (changed || error !== null) emit(e)
  }

  for (const { id, config } of devices) {
    const factory = adapters[id]
    if (!factory) continue
    const adapter = factory()
    const pollMs = (config as { pollIntervalMs?: number })?.pollIntervalMs ?? adapter.capabilities.pollInterval ?? 5000
    entries.set(id, {
      snap: { id, name: adapter.name, status: 'connecting', state: null, lastUpdate: null, since: iso(), error: null },
      adapter,
      config,
      staleAfterMs: Math.max(MIN_STALE_MS, 3 * pollMs),
      connected: false,
      retryTimer: null,
      generation: 0,
    })
  }

  async function connectLoop(e: Entry, attempt = 0): Promise<void> {
    const generation = e.generation
    e.adapter.onStateUpdate = (state) => {
      if (generation !== e.generation) return
      e.snap = { ...e.snap, state, lastUpdate: iso(), error: null }
      if (e.snap.status !== 'connected') e.snap = { ...e.snap, status: 'connected', since: iso() }
      emit(e)
    }
    try {
      await e.adapter.connect(e.config)
      if (generation !== e.generation || !running) return
      e.connected = true
    } catch (err) {
      if (generation !== e.generation || !running) return
      setStatus(e, 'offline', err instanceof Error ? err.message : String(err))
      const delay = Math.min(retry.maxMs, retry.initialMs * 2 ** attempt)
      e.retryTimer = setTimeout(() => {
        e.retryTimer = null
        connectLoop(e, attempt + 1).catch(() => {})
      }, delay)
    }
  }

  async function reconnect(e: Entry): Promise<void> {
    e.generation++
    e.connected = false
    await e.adapter.disconnect().catch(() => {})
    if (running) connectLoop(e).catch(() => {})
  }

  function check() {
    const now = Date.now()
    for (const e of Array.from(entries.values())) {
      if (!e.connected) continue
      const age = e.snap.lastUpdate ? now - Date.parse(e.snap.lastUpdate) : Infinity
      if (age > e.staleAfterMs && e.snap.status === 'connected') {
        // "since" is when the values stopped, not when we noticed.
        e.snap = { ...e.snap, status: 'offline', since: e.snap.lastUpdate ?? iso() }
        emit(e)
      }
      if (e.snap.status === 'offline' && now - Date.parse(e.snap.since) > reconnectAfterMs) {
        reconnect(e).catch(() => {})
      }
    }
  }

  return {
    start() {
      if (running) return
      running = true
      for (const e of Array.from(entries.values())) connectLoop(e).catch(() => {})
      watchdog = setInterval(check, checkEveryMs)
    },
    stop() {
      running = false
      if (watchdog) clearInterval(watchdog)
      watchdog = null
      for (const e of Array.from(entries.values())) {
        e.generation++
        if (e.retryTimer) clearTimeout(e.retryTimer)
        e.retryTimer = null
        e.connected = false
        e.adapter.disconnect().catch(() => {})
      }
    },
    snapshot: () => Array.from(entries.values()).map((e) => ({ ...e.snap })),
    subscribe(listener) {
      listeners.add(listener)
      return () => listeners.delete(listener)
    },
    adapter<T extends BaseAdapter<unknown>>(id: string): T | null {
      return (entries.get(id)?.adapter as T | undefined) ?? null
    },
  }
}

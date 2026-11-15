'use client'

import { useEffect, useState } from 'react'
import type { DeviceSnapshot } from '@/lib/integrations/runtime'
import type { OwnerSettings } from '@/lib/settings'

export interface HomeView {
  devices: Record<string, DeviceSnapshot>
  settings: OwnerSettings | null
  configError: string | null
  /** True while the server stream is up; false after it dropped; null before the first snapshot. */
  live: boolean | null
  now: number
}

interface SnapshotEvent {
  devices: DeviceSnapshot[]
  settings: OwnerSettings
  configError: string | null
}

export function useHome(): HomeView {
  const [devices, setDevices] = useState<Record<string, DeviceSnapshot>>({})
  const [settings, setSettings] = useState<OwnerSettings | null>(null)
  const [configError, setConfigError] = useState<string | null>(null)
  const [live, setLive] = useState<boolean | null>(null)
  const [now, setNow] = useState(() => Date.now())

  useEffect(() => {
    const es = new EventSource('/api/stream')
    es.addEventListener('snapshot', (e: MessageEvent) => {
      const data = JSON.parse(e.data) as SnapshotEvent
      setDevices(Object.fromEntries(data.devices.map((d) => [d.id, d])))
      setSettings(data.settings)
      setConfigError(data.configError)
      setLive(true)
    })
    es.addEventListener('device', (e: MessageEvent) => {
      const d = JSON.parse(e.data) as DeviceSnapshot
      setDevices((prev) => ({ ...prev, [d.id]: d }))
    })
    // EventSource reconnects on its own and the server resends a full snapshot.
    es.onerror = () => setLive((prev) => (prev === null ? null : false))
    return () => es.close()
  }, [])

  // Ages ("updated 12 s ago") need a ticking clock even when nothing arrives.
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(timer)
  }, [])

  return { devices, settings, configError, live, now }
}

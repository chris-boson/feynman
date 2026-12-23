'use client'

import Link from 'next/link'
import { useEffect, useRef, useState } from 'react'
import type { IntegrationInstance } from '@/lib/integrations/types'
import type { WidgetProps } from '@/lib/widget-types'

interface SolarState {
  solarProductionW: number | null
  homeConsumptionW: number | null
  gridPowerW: number | null
  batterySoC: number | null
  batteryPowerW: number | null
  batteryInstalled: boolean
}

function fmt(watts: number | null): string {
  if (watts === null) return '—'
  const abs = Math.abs(watts)
  if (abs >= 1000) return `${(watts / 1000).toFixed(2)} kW`
  return `${Math.round(watts)} W`
}

function Row({ label, value, sub }: { label: string; value: string; sub?: string }) {
  return (
    <div className="flex items-center justify-between py-1.5 border-b border-border last:border-0">
      <span className="text-sm text-muted-foreground">{label}</span>
      <span className="text-sm font-medium tabular-nums">
        {value}
        {sub && <span className="ml-1 text-xs text-muted-foreground">{sub}</span>}
      </span>
    </div>
  )
}

/**
 * Falls back to the Kostal integration on the server, because widget config is
 * stored per browser and a new device starts without one.
 * Returns null when there is none, undefined while looking.
 */
function useSolarInstanceId(configuredId: string | undefined) {
  const [foundId, setFoundId] = useState<string | null | undefined>()

  useEffect(() => {
    if (configuredId) return
    let cancelled = false

    fetch('/api/integrations')
      .then((res) => res.json())
      .then((data: { integrations: IntegrationInstance[] }) => {
        const kostal = data.integrations.find((i) => i.adapterId === 'kostal')
        if (!cancelled) setFoundId(kostal?.id ?? null)
      })
      .catch(() => {
        if (!cancelled) setFoundId(null)
      })

    return () => {
      cancelled = true
    }
  }, [configuredId])

  return configuredId ?? foundId
}

export function SolarWidget({ widget }: WidgetProps) {
  const instanceId = useSolarInstanceId(
    widget.config.instanceId as string | undefined
  )
  const [state, setState] = useState<SolarState | null>(null)
  const [error, setError] = useState<string | null>(null)
  const esRef = useRef<EventSource | null>(null)

  useEffect(() => {
    if (!instanceId) return

    const es = new EventSource(`/api/integrations/events?integrationIds=${instanceId}`)
    esRef.current = es

    es.addEventListener('state_update', (e: MessageEvent) => {
      try {
        const data = JSON.parse(e.data)
        setState(data.payload as SolarState)
        setError(null)
      } catch {}
    })

    es.addEventListener('connection_changed', (e: MessageEvent) => {
      try {
        const data = JSON.parse(e.data)
        if (data.payload?.status === 'error') {
          setError('Integration disconnected')
        }
      } catch {}
    })

    es.onerror = () => setError('Connection lost')

    return () => {
      es.close()
      esRef.current = null
    }
  }, [instanceId])

  if (instanceId === null) {
    return (
      <div className="flex h-full items-center justify-center p-4 text-center text-sm text-muted-foreground">
        <Link href="/integrations" className="underline">
          Connect your inverter
        </Link>
      </div>
    )
  }

  if (error) {
    return (
      <div className="flex h-full items-center justify-center p-4 text-center text-sm text-destructive">
        {error}
      </div>
    )
  }

  if (!state) {
    return (
      <div className="flex h-full flex-col gap-2 p-4">
        {[...Array(4)].map((_, i) => (
          <div key={i} className="h-7 animate-pulse rounded bg-muted" />
        ))}
      </div>
    )
  }

  const gridSign = state.gridPowerW !== null && state.gridPowerW < 0 ? 'feed-in' : 'draw'

  return (
    <div className="flex h-full flex-col p-4">
      <Row label="Solar" value={fmt(state.solarProductionW)} />
      <Row label="Home" value={fmt(state.homeConsumptionW)} />
      <Row label="Grid" value={fmt(state.gridPowerW)} sub={state.gridPowerW !== null ? gridSign : undefined} />
      {state.batteryInstalled && (
        <>
          <Row label="Battery" value={fmt(state.batteryPowerW)} sub={state.batteryPowerW !== null ? (state.batteryPowerW >= 0 ? 'discharging' : 'charging') : undefined} />
          <Row label="Battery SoC" value={state.batterySoC !== null ? `${Math.round(state.batterySoC)}%` : '—'} />
        </>
      )}
    </div>
  )
}

export function SolarIcon({ className }: { className?: string }) {
  return (
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className={className}>
      <circle cx="12" cy="12" r="4" />
      <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41" />
    </svg>
  )
}

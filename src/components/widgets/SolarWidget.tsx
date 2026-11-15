'use client'

import type { WidgetProps } from '@/lib/widget-types'
import { useIntegrationState } from '@/hooks/useIntegrationState'
import type { KostalState } from '@/lib/integrations/adapters/kostal/types'

type SolarState = Pick<
  KostalState,
  'solarProductionW' | 'homeConsumptionW' | 'gridPowerW' | 'batterySoC' | 'batteryPowerW' | 'batteryInstalled' | 'energyStats' | 'lastUpdated'
>

function fmt(watts: number | null): string {
  if (watts === null) return '—'
  const abs = Math.abs(watts)
  if (abs >= 1000) return `${(Math.abs(watts) / 1000).toFixed(2)} kW`
  return `${Math.abs(Math.round(watts))} W`
}

function fmtEnergy(wh: number | null): string {
  if (wh === null) return '—'
  if (wh >= 1000) return `${(wh / 1000).toFixed(2)} kWh`
  return `${Math.round(wh)} Wh`
}

type Badge = { label: string; color: 'green' | 'blue' | 'amber' | 'muted' }

function Row({ label, value, badge }: { label: string; value: string; badge?: Badge }) {
  const colorMap = {
    green: 'text-green-600 dark:text-green-400',
    blue:  'text-blue-600 dark:text-blue-400',
    amber: 'text-amber-600 dark:text-amber-400',
    muted: 'text-muted-foreground',
  }
  return (
    <div className="flex items-center justify-between py-1.5 border-b border-border last:border-0">
      <span className="text-sm text-muted-foreground">{label}</span>
      <span className="flex items-center gap-1.5 text-sm font-medium tabular-nums">
        {value}
        {badge && (
          <span className={`text-xs font-normal ${colorMap[badge.color]}`}>{badge.label}</span>
        )}
      </span>
    </div>
  )
}

export function SolarWidget({ widget }: WidgetProps) {
  const { state, status, stale, error } = useIntegrationState<SolarState>('kostal', {
    instanceId: widget.config.instanceId as string | undefined,
  })

  if (status === 'missing') {
    return (
      <div className="flex h-full items-center justify-center p-4 text-center text-sm text-muted-foreground">
        No solar integration connected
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

  if (!state && (status === 'error' || status === 'disconnected')) {
    return (
      <div className="flex h-full items-center justify-center p-4 text-center text-sm text-muted-foreground">
        Solar integration offline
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

  const gridBadge: Badge | undefined = state.gridPowerW !== null
    ? state.gridPowerW < -10
      ? { label: 'feed-in', color: 'green' }
      : state.gridPowerW > 10
        ? { label: 'draw', color: 'amber' }
        : { label: 'balanced', color: 'muted' }
    : undefined

  const batBadge: Badge | undefined = state.batteryPowerW !== null
    ? state.batteryPowerW > 10
      ? { label: 'discharging', color: 'amber' }
      : state.batteryPowerW < -10
        ? { label: 'charging', color: 'green' }
        : { label: 'idle', color: 'muted' }
    : undefined

  return (
    <div className={`flex h-full flex-col p-4 ${stale ? 'opacity-60' : ''}`}>
      {stale && <p className="mb-1 text-xs text-amber-600 dark:text-amber-400">Stale — no update for a while</p>}
      <Row label="Solar" value={fmt(state.solarProductionW)} />
      <Row label="Home" value={fmt(state.homeConsumptionW)} />
      <Row label="Grid" value={fmt(state.gridPowerW)} badge={gridBadge} />
      {state.batteryInstalled && (
        <>
          <Row label="Battery" value={fmt(state.batteryPowerW)} badge={batBadge} />
          <Row label="Battery SoC" value={state.batterySoC !== null ? `${Math.round(state.batterySoC)}%` : '—'} />
        </>
      )}
      {state.energyStats && (
        <>
          <div className="mt-2 border-t border-border pt-2">
            <Row label="Solar today" value={fmtEnergy(state.energyStats.solarTodayWh)} />
            <Row label="Yield today" value={fmtEnergy(state.energyStats.yieldTodayWh)} />
            <Row label="Consumed today" value={fmtEnergy(state.energyStats.homeConsumptionTodayWh)} />
            {state.energyStats.autarkyPercent !== null && (
              <Row label="Autarky" value={`${Math.round(state.energyStats.autarkyPercent)}%`} />
            )}
          </div>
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

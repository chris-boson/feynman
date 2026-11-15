import type { IntegrationView } from '@/hooks/useIntegrationState'
import type { KostalState } from '@/lib/integrations/adapters/kostal/types'
import { computeFlows } from '@/lib/energy/flow'
import { formatPercent, formatW, formatWh } from '@/lib/energy/format'
import { DeviceCard, Stat } from './DeviceCard'

export function BatteryCard({ view }: { view: IntegrationView<KostalState> }) {
  const s = view.state
  const battery = s
    ? computeFlows({ solarW: null, homeW: null, gridW: null, batteryW: s.batteryPowerW, batterySoC: s.batterySoC, rodW: null }).battery
    : null
  const soc = s?.batterySoC ?? null

  return (
    <DeviceCard title="Battery" view={view} missingText="No inverter in feynman.config.json.">
      {s && !s.batteryInstalled ? (
        <p className="text-sm text-muted-foreground">The inverter reports no battery.</p>
      ) : (
        <>
          <div className="mb-3 flex items-center gap-3">
            <div
              className="h-3 flex-1 overflow-hidden rounded-full bg-muted"
              role="meter"
              aria-label="State of charge"
              aria-valuemin={0}
              aria-valuemax={100}
              aria-valuenow={soc ?? undefined}
            >
              <div className="h-full rounded-full bg-emerald-500" style={{ width: `${Math.max(0, Math.min(100, soc ?? 0))}%` }} />
            </div>
            <span className="w-12 text-right text-sm font-semibold tabular-nums">{formatPercent(soc)}</span>
          </div>
          <Stat label="Power" value={formatW(battery?.w)} note={battery?.direction} />
          <Stat label="Charged today" value={formatWh(s?.energyStats?.batteryChargeTodayWh)} />
          <Stat label="Discharged today" value={formatWh(s?.energyStats?.batteryDischargeTodayWh)} />
        </>
      )}
    </DeviceCard>
  )
}


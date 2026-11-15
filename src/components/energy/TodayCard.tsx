import type { IntegrationView } from '@/hooks/useIntegrationState'
import type { KostalState } from '@/lib/integrations/adapters/kostal/types'
import { formatPercent, formatWh } from '@/lib/energy/format'
import { DeviceCard, Stat } from './DeviceCard'

export function TodayCard({ view }: { view: IntegrationView<KostalState> }) {
  const e = view.state?.energyStats ?? null

  return (
    <DeviceCard title="Today" view={view} missingText="No inverter in feynman.config.json.">
      {view.state && !e ? (
        <p className="text-sm text-muted-foreground">Daily statistics are not available.</p>
      ) : (
        <>
          <Stat label="Solar" value={formatWh(e?.solarTodayWh)} />
          <Stat label="Inverter output" value={formatWh(e?.yieldTodayWh)} />
          <Stat label="House" value={formatWh(e?.homeConsumptionTodayWh)} />
          <div className="py-1.5 pl-3">
            <Stat label="from solar" value={formatWh(e?.homeFromPvTodayWh)} />
            <Stat label="from battery" value={formatWh(e?.homeFromBatteryTodayWh)} />
            <Stat label="from grid" value={formatWh(e?.homeFromGridTodayWh)} />
          </div>
          <Stat label="Self-sufficiency" value={formatPercent(e?.autarkyPercent)} />
          <Stat label="Own consumption rate" value={formatPercent(e?.ownConsumptionRatePercent)} />
        </>
      )}
    </DeviceCard>
  )
}

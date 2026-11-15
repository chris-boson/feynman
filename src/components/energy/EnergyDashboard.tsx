'use client'

import { useIntegrationState } from '@/hooks/useIntegrationState'
import type { KostalState } from '@/lib/integrations/adapters/kostal/types'
import type { MyPvState } from '@/lib/integrations/adapters/mypv/types'
import { computeFlows } from '@/lib/energy/flow'
import { EnergyFlow } from './EnergyFlow'
import { BatteryCard } from './BatteryCard'
import { HeatingRodCard } from './HeatingRodCard'
import { TodayCard } from './TodayCard'
import { HistoryPanel } from './HistoryPanel'

export function EnergyDashboard() {
  const inverter = useIntegrationState<KostalState>('kostal', { staleAfterMs: 30000 })
  const rod = useIntegrationState<MyPvState>('mypv', { staleAfterMs: 60000 })

  const k = inverter.state
  // A stale rod reading would put old watts into the house split, so leave the split out instead.
  const rodW = rod.state && !rod.stale && rod.status === 'connected' ? rod.state.powerW : null
  const flows = k
    ? computeFlows({
        solarW: k.solarProductionW,
        homeW: k.homeConsumptionW,
        gridW: k.gridPowerW,
        batteryW: k.batteryInstalled ? k.batteryPowerW : null,
        batterySoC: k.batterySoC,
        rodW,
      })
    : null

  return (
    <div className="space-y-4">
      <div className={inverter.stale ? 'opacity-60' : undefined}>
        <EnergyFlow flows={flows} />
      </div>
      {inverter.status === 'missing' && (
        <p className="text-sm text-muted-foreground">
          The flow needs the inverter integration. <a href="/integrations" className="underline">Add it under Integrations</a>.
        </p>
      )}
      <div className="grid gap-4 md:grid-cols-3">
        <BatteryCard view={inverter} />
        <HeatingRodCard view={rod} />
        <TodayCard view={inverter} />
      </div>
      <HistoryPanel />
    </div>
  )
}

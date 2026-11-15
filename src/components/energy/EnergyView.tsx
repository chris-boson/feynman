import type { HomeView } from '@/hooks/useHome'
import type { KostalState } from '@/lib/integrations/adapters/kostal/types'
import type { MyPvState } from '@/lib/integrations/adapters/mypv/types'
import type { DeviceSnapshot } from '@/lib/integrations/runtime'
import type { NodeId } from '@/lib/energy/now'
import { computeNow } from '@/lib/energy/now'
import { computeSurplus } from '@/lib/energy/surplus'
import { todayTotals } from '@/lib/energy/today'
import { FlowDiagram, type NodeHealth } from './FlowDiagram'
import { SurplusPanel } from './SurplusPanel'
import { TodayRow } from './TodayRow'
import { DEVICE_LABEL, HealthStrip, offlineText } from './HealthStrip'

function healthOf(device: DeviceSnapshot | undefined, now: number, loaded: boolean): NodeHealth {
  if (!loaded) return { offline: true, offlineText: 'connecting' }
  if (!device) return { offline: true, offlineText: 'not configured' }
  if (device.status === 'offline') return { offline: true, offlineText: offlineText(device, now) }
  if (device.status === 'connecting' && !device.state) return { offline: true, offlineText: 'connecting' }
  return { offline: false }
}

export function EnergyView({ home }: { home: HomeView }) {
  const { devices, settings, now } = home
  const inverterDevice = devices.kostal
  const rodDevice = devices.mypv
  const inverterHealth = healthOf(inverterDevice, now, settings !== null)
  const rodHealth = healthOf(rodDevice, now, settings !== null)

  // Offline devices keep their last state for reference, but no stale watts go into today's picture.
  const k = !inverterHealth.offline ? (inverterDevice?.state as KostalState | null) : null
  const rod = !rodHealth.offline ? (rodDevice?.state as MyPvState | null) : null

  const nowModel =
    k && settings
      ? computeNow(
          {
            solarW: k.solarProductionW,
            homeW: k.homeConsumptionW,
            gridW: k.gridPowerW,
            batteryW: k.batteryInstalled ? k.batteryPowerW : null,
            socPercent: k.batterySoC,
            batteryCapacityWh: k.batteryCapacityWh ?? null,
            homeFromPvW: k.homeFromPvW,
            homeFromBatteryW: k.homeFromBatteryW,
            homeFromGridW: k.homeFromGridW,
            pvToBatteryW: k.pvToBatteryW ?? null,
            gridToBatteryW: k.gridToBatteryW ?? null,
            batteryToGridW: k.batteryToGridW ?? null,
            rodW: rod?.powerW ?? null,
          },
          settings
        )
      : null

  const surplus =
    nowModel && settings && k
      ? computeSurplus({
          solarW: k.solarProductionW,
          gridW: k.gridPowerW,
          batteryW: k.batteryPowerW,
          rodW: rod?.powerW ?? null,
          car: nowModel.car,
          minChargeW: settings.car.minChargeW,
        })
      : null

  const inverterNodes: NodeId[] = ['solar', 'grid', 'battery', 'house', 'car']
  const health: Partial<Record<NodeId, NodeHealth>> = { rod: rodHealth }
  for (const id of inverterNodes) health[id] = inverterHealth

  const headline = home.configError
    ? 'Config problem'
    : !settings
      ? 'Connecting…'
      : nowModel
        ? nowModel.sentence
        : inverterDevice
          ? `${DEVICE_LABEL.kostal} ${inverterHealth.offlineText}`
          : 'No inverter configured'

  return (
    <div className="space-y-4">
      <header className="space-y-1">
        <h1 className="text-xl font-semibold leading-tight text-slate-900 sm:text-2xl">{headline}</h1>
        {home.configError && <p className="text-sm text-red-700">{home.configError}</p>}
        <HealthStrip devices={Object.values(devices)} live={home.live} now={now} />
      </header>

      <div className="grid gap-4 md:grid-cols-[minmax(0,3fr)_minmax(0,2fr)] md:items-start">
        <section className="rounded-xl border border-slate-200 bg-white p-2 sm:p-4" aria-label="Power flow">
          <FlowDiagram now={nowModel} waterTempC={rod?.waterTempC ?? null} health={health} />
        </section>
        <SurplusPanel surplus={surplus} />
      </div>

      <TodayRow totals={k ? todayTotals(k.energyStats) : []} />
    </div>
  )
}

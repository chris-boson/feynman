import { describe, it, expect, afterEach } from 'vitest'
import { render, screen, cleanup } from '@testing-library/react'
import { BatteryCard } from '@/components/energy/BatteryCard'
import { HeatingRodCard } from '@/components/energy/HeatingRodCard'
import { TodayCard } from '@/components/energy/TodayCard'
import { EnergyFlow } from '@/components/energy/EnergyFlow'
import type { IntegrationView } from '@/hooks/useIntegrationState'
import type { KostalState } from '@/lib/integrations/adapters/kostal/types'
import type { MyPvState } from '@/lib/integrations/adapters/mypv/types'
import { computeFlows } from '@/lib/energy/flow'

afterEach(cleanup)

function view<T>(overrides: Partial<IntegrationView<T>>): IntegrationView<T> {
  return { state: null, status: 'connected', stale: false, error: null, instanceId: 'x', ...overrides }
}

const kostal = {
  online: true,
  lastUpdated: new Date(),
  solarProductionW: 1425,
  pvStringsW: [1425],
  homeConsumptionW: 1824,
  homeFromPvW: 1376,
  homeFromBatteryW: 0,
  homeFromGridW: 446,
  gridPowerW: 444,
  batterySoC: 5,
  batteryPowerW: -1,
  batteryInstalled: true,
  unavailableFields: [],
  energyStats: {
    solarTodayWh: 1358.4,
    yieldTodayWh: 956.7,
    homeConsumptionTodayWh: 35485.1,
    homeFromPvTodayWh: 947.3,
    homeFromBatteryTodayWh: 7.6,
    homeFromGridTodayWh: 34529.5,
    gridFeedInTodayWh: null,
    batteryChargeTodayWh: 281.1,
    batteryDischargeTodayWh: 8.2,
    autarkyPercent: 2.7,
    ownConsumptionRatePercent: 99.8,
  },
} satisfies KostalState

const rod = {
  online: true,
  lastUpdated: new Date(),
  powerW: 0,
  boostPowerW: 0,
  waterTempC: 59.5,
  targetTempC: 74.7,
  boostActive: false,
  blockActive: false,
  statusCode: 3,
  controlState: 'Conn. to Adj.Modbus P=-9',
  surplusW: -9,
  deviceModel: 'AC ELWA-E',
  firmware: '00206.02',
  tempScaleVerified: false,
  unavailableFields: [],
} as unknown as MyPvState

const cards = [
  ['BatteryCard', (v: IntegrationView<KostalState>) => <BatteryCard view={v} />],
  ['TodayCard', (v: IntegrationView<KostalState>) => <TodayCard view={v} />],
] as const

describe.each(cards)('%s', (_name, renderCard) => {
  it('links to /integrations when the integration is missing', () => {
    render(renderCard(view<KostalState>({ status: 'missing' })))
    expect(screen.getByRole('link', { name: /integrations/i }).getAttribute('href')).toBe('/integrations')
  })

  it('marks stale data', () => {
    render(renderCard(view<KostalState>({ state: kostal, stale: true })))
    expect(screen.getByText(/stale/i)).toBeTruthy()
  })
})

describe('HeatingRodCard', () => {
  it('links to /integrations when the integration is missing', () => {
    render(<HeatingRodCard view={view<MyPvState>({ status: 'missing' })} />)
    expect(screen.getByRole('link', { name: /integrations/i }).getAttribute('href')).toBe('/integrations')
  })

  it('marks stale data', () => {
    render(<HeatingRodCard view={view<MyPvState>({ state: rod, stale: true })} />)
    expect(screen.getByText(/stale/i)).toBeTruthy()
  })

  it('shows temperatures and flags the unverified scale', () => {
    render(<HeatingRodCard view={view<MyPvState>({ state: rod })} />)
    expect(screen.getByText('59.5 °C')).toBeTruthy()
    expect(screen.getByText(/unverified/i)).toBeTruthy()
  })

  it('shows offline when the device reports an error', () => {
    render(<HeatingRodCard view={view<MyPvState>({ state: rod, status: 'error' })} />)
    expect(screen.getByText(/offline/i)).toBeTruthy()
  })
})

describe('TodayCard', () => {
  it('shows solar from the PV inputs separately from inverter yield, and no feed-in row', () => {
    render(<TodayCard view={view<KostalState>({ state: kostal })} />)
    expect(screen.getByText('1.36 kWh')).toBeTruthy()
    expect(screen.getByText('957 Wh')).toBeTruthy()
    expect(screen.queryByText(/fed in/i)).toBeNull()
  })
})

describe('EnergyFlow', () => {
  it('shows directions and the assumed house split', () => {
    const flows = computeFlows({ solarW: 1425, homeW: 3000, gridW: -500, batteryW: 800, batterySoC: 40, rodW: 2000 })
    render(<EnergyFlow flows={flows} />)
    expect(screen.getByText(/exporting/i)).toBeTruthy()
    expect(screen.getByText(/discharging/i)).toBeTruthy()
    expect(screen.getByText(/assumed/i)).toBeTruthy()
  })

  it('renders placeholders before any data', () => {
    render(<EnergyFlow flows={null} />)
    expect(screen.getAllByText('—').length).toBeGreaterThan(0)
  })
})

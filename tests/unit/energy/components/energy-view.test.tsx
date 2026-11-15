import { afterEach, describe, expect, it } from 'vitest'
import { cleanup, render, screen } from '@testing-library/react'
import { EnergyView } from '@/components/energy/EnergyView'
import type { HomeView } from '@/hooks/useHome'
import type { DeviceSnapshot } from '@/lib/integrations/runtime'
import { defaultSettings } from '@/lib/settings'

afterEach(cleanup)

const NOW = Date.parse('2026-11-15T15:30:00+01:00')

const kostalState = {
  online: true,
  lastUpdated: new Date(NOW - 2000),
  solarProductionW: 425,
  pvStringsW: [425],
  homeConsumptionW: 653,
  homeFromPvW: 400.7,
  homeFromBatteryW: 251.3,
  homeFromGridW: 0,
  pvToBatteryW: 0,
  gridToBatteryW: 0,
  batteryToGridW: 0,
  gridPowerW: 0,
  batterySoC: 7,
  batteryPowerW: 271,
  batteryCapacityWh: 8760,
  batteryInstalled: true,
  unavailableFields: [],
  energyStats: null,
}

const rodState = { online: true, lastUpdated: new Date(NOW - 3000), powerW: 0, waterTempC: 62.5 }

function device(id: string, over: Partial<DeviceSnapshot>): DeviceSnapshot {
  return {
    id,
    name: id,
    status: 'connected',
    state: null,
    lastUpdate: new Date(NOW - 2000).toISOString(),
    since: new Date(NOW - 600000).toISOString(),
    error: null,
    ...over,
  }
}

function home(over: Partial<HomeView> = {}): HomeView {
  return {
    devices: {
      kostal: device('kostal', { state: kostalState }),
      mypv: device('mypv', { state: rodState }),
    },
    settings: defaultSettings(),
    configError: null,
    live: true,
    now: NOW,
    ...over,
  }
}

const node = (id: string) => screen.getByTestId(`node-${id}`)

describe('EnergyView', () => {
  it('states the situation and shows live values', () => {
    render(<EnergyView home={home()} />)
    expect(screen.getByRole('heading', { level: 1 }).textContent).toBe('Solar and battery cover the house')
    expect(node('battery').textContent).toContain('7 %')
    expect(node('battery').textContent).toContain('0.6 kWh left')
    expect(screen.getByTestId('flow-battery-house')).toBeTruthy()
  })

  it('before the first snapshot, says it is connecting rather than showing zeros', () => {
    render(<EnergyView home={home({ devices: {}, settings: null, live: null })} />)
    expect(screen.getByRole('heading', { level: 1 }).textContent).toBe('Connecting…')
    expect(node('solar').textContent).toContain('connecting')
    expect(screen.queryByText(/server not reachable/)).toBeNull()
  })

  it('greys out the inverter nodes and says since when it is offline', () => {
    const kostal = device('kostal', { status: 'offline', state: kostalState, since: '2026-11-15T13:02:00Z' })
    render(<EnergyView home={home({ devices: { ...home().devices, kostal } })} />)
    expect(screen.getByRole('heading', { level: 1 }).textContent).toBe('Inverter offline since 14:02')
    for (const id of ['solar', 'grid', 'battery', 'house', 'car']) {
      expect(node(id).getAttribute('data-offline')).toBe('true')
      expect(node(id).textContent).toContain('offline since 14:02')
    }
    // The last known watts are not presented as current.
    expect(node('house').textContent).not.toContain('653')
    expect(node('rod').getAttribute('data-offline')).toBeNull()
  })

  it('keeps the inverter picture when only the heating rod is offline', () => {
    const mypv = device('mypv', { status: 'offline', state: { ...rodState, powerW: 2500 }, since: '2026-11-15T14:20:00Z' })
    render(<EnergyView home={home({ devices: { ...home().devices, mypv } })} />)
    expect(node('rod').getAttribute('data-offline')).toBe('true')
    expect(node('rod').textContent).toContain('offline since 15:20')
    expect(screen.queryByTestId('flow-house-rod')).toBeNull()
    expect(screen.getByLabelText('Device health').textContent).toContain('Heating rod offline since 15:20')
  })

  it('says when the server stream dropped', () => {
    render(<EnergyView home={home({ live: false })} />)
    expect(screen.getByText(/server not reachable/)).toBeTruthy()
  })

  it('shows the config problem instead of a situation', () => {
    render(<EnergyView home={home({ devices: {}, configError: 'No config at /x/feynman.config.json.' })} />)
    expect(screen.getByRole('heading', { level: 1 }).textContent).toBe('Config problem')
    expect(screen.getByText(/No config at/)).toBeTruthy()
  })

  it('without day statistics, the today row says so instead of showing zeros', () => {
    render(<EnergyView home={home()} />)
    expect(screen.getByLabelText('Today').textContent).toContain('No totals from the inverter yet.')
  })

  it('marks the car as estimated and draws its line when the load says it is charging', () => {
    const night = { ...kostalState, solarProductionW: 0, homeConsumptionW: 8650, gridPowerW: 8650, homeFromGridW: 8650, homeFromPvW: 0, homeFromBatteryW: 0, batteryPowerW: 0 }
    render(<EnergyView home={home({ devices: { ...home().devices, kostal: device('kostal', { state: night }) } })} />)
    expect(screen.getByRole('heading', { level: 1 }).textContent).toBe('Buying 8.7 kW from the grid, car charging')
    expect(node('car').textContent).toContain('8.4 kW')
    expect(node('car').textContent).toContain('est.')
    expect(screen.getByTestId('flow-house-car').getAttribute('class')).toContain('flow-line-est')
    expect(screen.getByLabelText('Spare solar for the car').textContent).toContain('0 % on sun')
  })

  it('shows a balance gap rather than hiding it', () => {
    const flipped = { ...kostalState, solarProductionW: 6800, homeConsumptionW: 2900, gridPowerW: 2300, batteryPowerW: -1400, homeFromPvW: 2900, homeFromBatteryW: 0, pvToBatteryW: 1400 }
    render(<EnergyView home={home({ devices: { ...home().devices, kostal: device('kostal', { state: flipped }) } })} />)
    expect(node('house').textContent).toContain('unaccounted')
  })
})

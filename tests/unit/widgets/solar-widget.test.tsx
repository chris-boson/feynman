import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, screen, cleanup } from '@testing-library/react'
import type { IntegrationView } from '@/hooks/useIntegrationState'

const view: { current: IntegrationView<unknown> } = {
  current: { state: null, status: 'loading', stale: false, error: null, instanceId: null },
}
vi.mock('@/hooks/useIntegrationState', () => ({ useIntegrationState: () => view.current }))

import { SolarWidget } from '@/components/widgets/SolarWidget'

const widget = { id: 'w', type: 'solar', config: {} } as unknown as Parameters<typeof SolarWidget>[0]['widget']
const state = {
  lastUpdated: new Date().toISOString(),
  solarProductionW: 1200,
  homeConsumptionW: 500,
  gridPowerW: 0,
  batterySoC: 8,
  batteryPowerW: -600,
  batteryInstalled: true,
  energyStats: null,
}

afterEach(cleanup)

describe('SolarWidget', () => {
  it('says the integration is offline instead of loading forever', () => {
    view.current = { state: null, status: 'error', stale: false, error: null, instanceId: 'k' }
    render(<SolarWidget widget={widget} isEditing={false} onConfigChange={() => {}} />)
    expect(screen.getByText(/offline/i)).toBeTruthy()
  })

  it('marks stale values', () => {
    view.current = { state, status: 'connected', stale: true, error: null, instanceId: 'k' }
    render(<SolarWidget widget={widget} isEditing={false} onConfigChange={() => {}} />)
    expect(screen.getByText(/stale/i)).toBeTruthy()
  })
})

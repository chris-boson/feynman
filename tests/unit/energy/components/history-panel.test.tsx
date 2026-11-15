import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, screen, cleanup, waitFor } from '@testing-library/react'

vi.mock('@/components/energy/HistoryChart', () => ({
  HistoryChart: () => <div data-testid="chart" />,
}))

import { HistoryPanel } from '@/components/energy/HistoryPanel'

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
})

function stubFetch(status: number, body: unknown) {
  vi.stubGlobal('fetch', vi.fn(async () => ({ ok: status < 400, status, json: async () => body })))
}

describe('HistoryPanel', () => {
  it('says the heating rod has no history', async () => {
    stubFetch(200, { date: '2026-11-14', rows: [] })
    render(<HistoryPanel today="2026-11-15" />)
    expect(screen.getByText(/heating rod keeps no history/i)).toBeTruthy()
  })

  it('shows an empty state for a day without log rows', async () => {
    stubFetch(200, { date: '2026-11-15', rows: [] })
    render(<HistoryPanel today="2026-11-15" />)
    await waitFor(() => expect(screen.getByText(/no log data/i)).toBeTruthy())
  })

  it('shows the server error message', async () => {
    stubFetch(503, { error: { message: 'Inverter integration is not connected' } })
    render(<HistoryPanel today="2026-11-15" />)
    await waitFor(() => expect(screen.getByText(/not connected/i)).toBeTruthy())
  })

  it('renders the chart and totals table when rows arrive', async () => {
    stubFetch(200, {
      date: '2026-11-15',
      rows: [
        { t: '2026-11-15T09:00:00Z', pvW: 1000, batteryW: 0, socPercent: 5, homeFromBatteryW: 0, homeFromPvW: 800, homeFromGridW: 200 },
        { t: '2026-11-15T09:05:00Z', pvW: 1200, batteryW: 0, socPercent: 5, homeFromBatteryW: 0, homeFromPvW: 900, homeFromGridW: 100 },
      ],
    })
    render(<HistoryPanel today="2026-11-15" />)
    await waitFor(() => expect(screen.getByTestId('chart')).toBeTruthy())
    expect(screen.getByRole('table')).toBeTruthy()
  })
})

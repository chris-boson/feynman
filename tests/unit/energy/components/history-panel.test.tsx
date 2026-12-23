import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, screen, cleanup, waitFor, fireEvent } from '@testing-library/react'

vi.mock('@/components/energy/DayChart', () => ({ DayChart: () => <div data-testid="day-chart" />, Legend: () => null }))
vi.mock('@/components/energy/PeriodChart', () => ({ PeriodChart: () => <div data-testid="period-chart" /> }))

import { HistoryPanel } from '@/components/energy/HistoryPanel'

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
})

function stubFetch(status: number, body: unknown) {
  const fn = vi.fn(async (_url: string) => ({ ok: status < 400, status, json: async () => body }))
  vi.stubGlobal('fetch', fn)
  return fn
}

const totals = (date: string) => ({
  date,
  rows: 288,
  coverage: 1,
  solarWh: 5400,
  houseWh: 40100,
  houseFromPvWh: 4000,
  houseFromBatteryWh: 700,
  houseFromGridWh: 35400,
  boughtWh: 35400,
  batteryInWh: 1000,
  batteryOutWh: 800,
  carEstWh: 33000,
  exportCandidateWh: 1600,
})

const row = { t: '2026-11-14T09:00:00Z', pvW: 1000, batteryW: 0, socPercent: 5, homeFromBatteryW: 0, homeFromPvW: 800, homeFromGridW: 200, acW: 800, houseW: 1000, seconds: 300 }

describe('HistoryPanel', () => {
  it('shows an empty state for a day without log rows', async () => {
    stubFetch(200, { date: '2026-11-15', rows: [], totals: totals('2026-11-15') })
    render(<HistoryPanel today="2026-11-15" />)
    await waitFor(() => expect(screen.getByText(/no log data/i)).toBeTruthy())
  })

  it('shows the server error message', async () => {
    stubFetch(503, { error: { message: 'Inverter is not connected' } })
    render(<HistoryPanel today="2026-11-15" />)
    await waitFor(() => expect(screen.getByText(/not connected/i)).toBeTruthy())
  })

  it("does not repeat today's totals under today's chart", async () => {
    stubFetch(200, { date: '2026-11-15', rows: [row], totals: totals('2026-11-15') })
    render(<HistoryPanel today="2026-11-15" />)
    await waitFor(() => expect(screen.getByTestId('day-chart')).toBeTruthy())
    expect(screen.queryByText('Car (est.)')).toBeNull()
  })

  it("shows a past day's totals with the car marked as estimated", async () => {
    stubFetch(200, { date: '2026-11-14', rows: [row], totals: totals('2026-11-14') })
    render(<HistoryPanel today="2026-11-15" />)
    fireEvent.click(screen.getByLabelText('Earlier'))
    await waitFor(() => expect(screen.getByText('Car (est.)')).toBeTruthy())
    expect(screen.getByText('33.0 kWh')).toBeTruthy()
    expect(screen.getByText('Fed in')).toBeTruthy()
    expect(screen.getByText('1.6 kWh')).toBeTruthy()
  })

  it('week view asks for the seven finished days and says how far back data goes', async () => {
    const fetch = stubFetch(200, {
      days: [totals('2026-11-13'), totals('2026-11-14')],
      oldest: '2025-05-16',
      backfill: { earliest: '2025-05-16', missingDays: 120, lastError: null, active: true },
    })
    render(<HistoryPanel today="2026-11-15" />)
    fireEvent.click(screen.getByRole('tab', { name: 'Week' }))
    await waitFor(() => expect(screen.getByTestId('period-chart')).toBeTruthy())
    expect(fetch.mock.calls.at(-1)![0]).toBe('/api/energy/days?from=2026-11-08&to=2026-11-14')
    expect(screen.getByText(/Data from 16 May 2025 · loading older days, 120 to go/)).toBeTruthy()
    expect(screen.getByText('Fed in')).toBeTruthy()
    expect(screen.getByText('3 kWh')).toBeTruthy()
  })

  it('a period without cached days says so', async () => {
    stubFetch(200, { days: [], oldest: null, backfill: { earliest: null, missingDays: 0, lastError: null, active: false } })
    render(<HistoryPanel today="2026-11-15" />)
    fireEvent.click(screen.getByRole('tab', { name: 'Year' }))
    await waitFor(() => expect(screen.getByText('No days in this range yet.')).toBeTruthy())
  })
})

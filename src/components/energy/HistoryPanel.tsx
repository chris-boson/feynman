'use client'

import { useEffect, useState } from 'react'
import type { LogRow } from '@/lib/integrations/adapters/kostal/logdata'
import { dailyTotals, toChartPoints } from '@/lib/energy/history-chart'
import { berlinDate, shiftDate } from '@/lib/energy/dates'
import { formatWh } from '@/lib/energy/format'
import { HistoryChart } from './HistoryChart'

type Load = { kind: 'loading' } | { kind: 'error'; message: string } | { kind: 'ready'; rows: LogRow[] }

export function HistoryPanel({ today: todayProp }: { today?: string }) {
  const today = todayProp ?? berlinDate()
  const [date, setDate] = useState(today)
  const [load, setLoad] = useState<Load>({ kind: 'loading' })

  useEffect(() => {
    let cancelled = false
    setLoad({ kind: 'loading' })
    fetch(`/api/energy/history?date=${date}`)
      .then(async (res) => {
        const body = await res.json()
        if (cancelled) return
        if (!res.ok) {
          setLoad({ kind: 'error', message: body?.error?.message ?? `Request failed (${res.status})` })
          return
        }
        const rows = (body.rows as (Omit<LogRow, 't'> & { t: string })[]).map((r) => ({ ...r, t: new Date(r.t) }))
        setLoad({ kind: 'ready', rows })
      })
      .catch(() => {
        if (!cancelled) setLoad({ kind: 'error', message: 'Could not load history' })
      })
    return () => {
      cancelled = true
    }
  }, [date])

  const totals = load.kind === 'ready' ? dailyTotals(load.rows) : null

  return (
    <section className="rounded-lg border border-border bg-card p-4 text-card-foreground">
      <header className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <h2 className="text-sm font-semibold">History</h2>
        <div className="flex items-center gap-1">
          <button
            type="button"
            className="rounded-md px-2 py-1 text-sm hover:bg-muted"
            onClick={() => setDate(shiftDate(date, -1))}
            aria-label="Previous day"
          >
            ‹
          </button>
          <input
            type="date"
            value={date}
            max={today}
            onChange={(e) => e.target.value && setDate(e.target.value)}
            className="rounded-md border border-input bg-background px-2 py-1 text-sm"
            aria-label="Day"
          />
          <button
            type="button"
            className="rounded-md px-2 py-1 text-sm hover:bg-muted disabled:opacity-40"
            onClick={() => setDate(shiftDate(date, 1))}
            disabled={date >= today}
            aria-label="Next day"
          >
            ›
          </button>
        </div>
      </header>

      {load.kind === 'loading' && <div className="h-64 animate-pulse rounded bg-muted" aria-label="Loading" />}
      {load.kind === 'error' && <p className="text-sm text-destructive">{load.message}</p>}
      {load.kind === 'ready' && load.rows.length === 0 && (
        <p className="text-sm text-muted-foreground">No log data for this day.</p>
      )}
      {load.kind === 'ready' && load.rows.length > 0 && totals && (
        <>
          <HistoryChart points={toChartPoints(load.rows)} />
          <table className="mt-3 w-full text-sm">
            <caption className="sr-only">Energy totals for the day</caption>
            <tbody className="tabular-nums">
              {[
                ['Solar production', totals.solarWh],
                ['House', totals.houseWh],
                ['from solar', totals.fromPvWh],
                ['from battery', totals.fromBatteryWh],
                ['from grid', totals.fromGridWh],
              ].map(([label, wh]) => (
                <tr key={label as string} className="border-b border-border last:border-0">
                  <th scope="row" className="py-1 text-left font-normal text-muted-foreground">
                    {label}
                  </th>
                  <td className="py-1 text-right">{formatWh(wh as number)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </>
      )}
      <p className="mt-2 text-xs text-muted-foreground">
        From the inverter&apos;s 5-minute log. The heating rod keeps no history, so it is not shown here.
      </p>
    </section>
  )
}

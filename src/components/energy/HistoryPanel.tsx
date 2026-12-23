'use client'

import { useEffect, useState } from 'react'
import type { LogRow } from '@/lib/integrations/adapters/kostal/logdata'
import type { DayTotals, PeriodTotals } from '@/lib/energy/days'
import { sumDays } from '@/lib/energy/days'
import type { BackfillStatus } from '@/lib/energy/backfill'
import { toChartPoints } from '@/lib/energy/history-chart'
import { berlinDate, shiftDate } from '@/lib/energy/dates'
import { periodRange, toBars, type PeriodView } from '@/lib/energy/history-view'
import { formatKWh, formatPercent } from '@/lib/energy/format'
import { DayChart } from './DayChart'
import { PeriodChart } from './PeriodChart'

type View = 'day' | PeriodView
type Load<T> = { kind: 'loading' } | { kind: 'error'; message: string } | { kind: 'ready'; data: T }

interface DayResponse {
  rows: (Omit<LogRow, 't'> & { t: string })[]
  totals: DayTotals
}

interface DaysResponse {
  days: DayTotals[]
  oldest: string | null
  backfill: BackfillStatus
}

function useJson<T>(url: string, parse: (body: unknown) => T): Load<T> {
  const [load, setLoad] = useState<Load<T>>({ kind: 'loading' })
  useEffect(() => {
    let cancelled = false
    setLoad({ kind: 'loading' })
    fetch(url)
      .then(async (res) => {
        const body = await res.json()
        if (cancelled) return
        if (!res.ok) setLoad({ kind: 'error', message: body?.error?.message ?? `Request failed (${res.status})` })
        else setLoad({ kind: 'ready', data: parse(body) })
      })
      .catch(() => !cancelled && setLoad({ kind: 'error', message: 'Could not load history' }))
    return () => {
      cancelled = true
    }
    // parse is a stable module-level function at every call site
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [url])
  return load
}

const parseDay = (b: unknown) => {
  const body = b as DayResponse
  return { totals: body.totals, rows: body.rows.map((r) => ({ ...r, t: new Date(r.t) }) as LogRow) }
}
const parseDays = (b: unknown) => b as DaysResponse

const fmtDate = (d: string, opts: Intl.DateTimeFormatOptions) =>
  new Intl.DateTimeFormat('en-GB', { timeZone: 'UTC', ...opts }).format(new Date(`${d}T12:00:00Z`))

function Totals({ items }: { items: [string, string][] }) {
  return (
    <dl className="mt-3 flex flex-wrap gap-x-5 gap-y-1 text-sm">
      {items.map(([label, value]) => (
        <div key={label} className="flex items-baseline gap-1.5">
          <dt className="text-slate-500">{label}</dt>
          <dd className="font-semibold tabular-nums text-slate-900">{value}</dd>
        </div>
      ))}
    </dl>
  )
}

const periodItems = (p: PeriodTotals): [string, string][] => [
  ['Solar', formatKWh(p.solarWh, 0)],
  ['House', formatKWh(p.houseWh, 0)],
  ['Bought', formatKWh(p.boughtWh, 0)],
  ['Fed in', formatKWh(p.fedInWh, 0)],
  ['Car (est.)', formatKWh(p.carEstWh, 0)],
  ['Self-sufficient', formatPercent(p.selfSufficiencyPercent)],
]

function Nav({ label, onPrev, onNext, nextDisabled }: { label: React.ReactNode; onPrev: () => void; onNext: () => void; nextDisabled: boolean }) {
  return (
    <div className="flex items-center gap-1">
      <button type="button" className="rounded-md px-4 py-2.5 text-lg leading-none sm:px-2 sm:py-1 text-slate-600 hover:bg-slate-100" onClick={onPrev} aria-label="Earlier">
        ‹
      </button>
      <div className="min-w-0 text-sm tabular-nums text-slate-700">{label}</div>
      <button
        type="button"
        className="rounded-md px-4 py-2.5 text-lg leading-none sm:px-2 sm:py-1 text-slate-600 hover:bg-slate-100 disabled:opacity-30"
        onClick={onNext}
        disabled={nextDisabled}
        aria-label="Later"
      >
        ›
      </button>
    </div>
  )
}

function DayView({ date, today }: { date: string; today: string }) {
  const load = useJson(`/api/energy/history?date=${date}`, parseDay)
  if (load.kind === 'loading') return <div className="h-72 animate-pulse rounded bg-slate-100" aria-label="Loading" />
  if (load.kind === 'error') return <p className="text-sm text-red-700">{load.message}</p>
  if (load.data.rows.length === 0) return <p className="text-sm text-slate-500">No log data for this day.</p>
  const t = load.data.totals
  return (
    <>
      <DayChart date={date} points={toChartPoints(load.data.rows)} />
      {/* Today's totals are already in the Today row above. */}
      {date !== today && (
        <Totals
          items={[
            ['Solar', formatKWh(t.solarWh)],
            ['House', formatKWh(t.houseWh)],
            ['Bought', formatKWh(t.boughtWh)],
            ['Fed in', formatKWh(t.exportCandidateWh)],
            ['Car (est.)', formatKWh(t.carEstWh)],
          ]}
        />
      )}
    </>
  )
}

function PeriodViewPanel({ view, offset, lastDay }: { view: PeriodView; offset: number; lastDay: string }) {
  const range = periodRange(view, offset, lastDay)
  const load = useJson(`/api/energy/days?from=${range.from}&to=${range.to}`, parseDays)
  if (load.kind === 'loading') return <div className="h-72 animate-pulse rounded bg-slate-100" aria-label="Loading" />
  if (load.kind === 'error') return <p className="text-sm text-red-700">{load.message}</p>
  const { days, oldest, backfill } = load.data
  return (
    <>
      {days.length === 0 ? (
        <p className="py-8 text-center text-sm text-slate-500">No days in this range yet.</p>
      ) : (
        <>
          <PeriodChart bars={toBars(view, days, range)} />
          <Totals items={periodItems(sumDays(days))} />
        </>
      )}
      <p className="mt-2 text-xs text-slate-500">
        {oldest ? `Data from ${fmtDate(oldest, { day: 'numeric', month: 'short', year: 'numeric' })}` : 'No days loaded yet'}
        {backfill.missingDays > 0 && ` · loading older days, ${backfill.missingDays} to go`}
        {backfill.lastError && ' · inverter log not reachable, retrying'}
      </p>
    </>
  )
}

const VIEWS: { id: View; label: string }[] = [
  { id: 'day', label: 'Day' },
  { id: 'week', label: 'Week' },
  { id: 'month', label: '30 days' },
  { id: 'year', label: 'Year' },
]

export function HistoryPanel({ today: todayProp }: { today?: string }) {
  const today = todayProp ?? berlinDate()
  const lastDay = shiftDate(today, -1)
  const [view, setView] = useState<View>('day')
  const [date, setDate] = useState(today)
  const [offset, setOffset] = useState(0)

  const selectView = (v: View) => {
    setView(v)
    setOffset(0)
  }

  return (
    <section className="rounded-xl border border-slate-200 bg-white p-4" aria-label="History">
      <header className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <div className="flex rounded-lg bg-slate-100 p-0.5 text-sm" role="tablist">
          {VIEWS.map((v) => (
            <button
              key={v.id}
              type="button"
              role="tab"
              aria-selected={view === v.id}
              onClick={() => selectView(v.id)}
              className={`rounded-md px-2.5 py-2.5 sm:py-1 ${view === v.id ? 'bg-white font-medium text-slate-900 shadow-sm' : 'text-slate-600'}`}
            >
              {v.label}
            </button>
          ))}
        </div>
        {view === 'day' ? (
          <Nav
            label={
              <input
                type="date"
                value={date}
                max={today}
                onChange={(e) => e.target.value && setDate(e.target.value)}
                className="rounded-md border border-slate-200 bg-white px-2 py-2 text-sm sm:py-0.5"
                aria-label="Day"
              />
            }
            onPrev={() => setDate(shiftDate(date, -1))}
            onNext={() => setDate(shiftDate(date, 1))}
            nextDisabled={date >= today}
          />
        ) : (
          <Nav
            label={periodRange(view, offset, lastDay).label}
            onPrev={() => setOffset(offset + 1)}
            onNext={() => setOffset(Math.max(0, offset - 1))}
            nextDisabled={offset === 0}
          />
        )}
      </header>
      {view === 'day' ? (
        <DayView date={date} today={today} />
      ) : (
        <PeriodViewPanel view={view} offset={offset} lastDay={lastDay} />
      )}
    </section>
  )
}

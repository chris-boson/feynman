'use client'

import { Bar as RBar, CartesianGrid, ComposedChart, Line, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts'
import type { Bar } from '@/lib/energy/history-view'
import { Legend } from './DayChart'

const axis = { stroke: '#94a3b8', fontSize: 11, tickLine: false }
const kwh = (v: number | null) => (v === null ? '—' : `${v.toFixed(1)} kWh`)

const STACK = [
  { key: 'fromPv', name: 'from solar', color: 'var(--energy-from-pv)' },
  { key: 'fromBattery', name: 'from battery', color: 'var(--energy-battery)' },
  { key: 'fromGrid', name: 'from grid', color: 'var(--energy-grid)' },
] as const

function Tip({ active, payload }: { active?: boolean; payload?: { payload: Bar }[] }) {
  const b = payload?.[0]?.payload
  if (!active || !b) return null
  if (b.solar === null) return <div className="rounded-md border border-slate-200 bg-white px-2 py-1 text-xs">No data</div>
  const house = (b.fromPv ?? 0) + (b.fromBattery ?? 0) + (b.fromGrid ?? 0)
  return (
    <div className="rounded-md border border-slate-200 bg-white px-2 py-1.5 text-xs shadow-sm">
      <div className="mb-1 font-medium text-slate-900">
        {b.key}
        {b.days > 1 ? ` (${b.days} days)` : ''}
      </div>
      <div className="grid grid-cols-[auto_auto] gap-x-3 tabular-nums text-slate-600">
        <span style={{ color: 'var(--energy-solar)' }}>Solar</span>
        <span className="text-right">{kwh(b.solar)}</span>
        <span className="font-medium text-slate-900">House</span>
        <span className="text-right font-medium text-slate-900">{kwh(house)}</span>
        {STACK.map((s) => (
          <span key={s.key} className="contents">
            <span style={{ color: s.color }}>{s.name}</span>
            <span className="text-right">{kwh(b[s.key])}</span>
          </span>
        ))}
        <span>Bought</span>
        <span className="text-right">{kwh(b.bought)}</span>
        <span>Fed in</span>
        <span className="text-right">{kwh(b.fedIn)}</span>
        <span>Car (est.)</span>
        <span className="text-right">{kwh(b.car)}</span>
      </div>
    </div>
  )
}

export function PeriodChart({ bars }: { bars: Bar[] }) {
  return (
    <div>
      <div className="h-56 sm:h-64" aria-label="Solar production and house use per period, kWh">
        <ResponsiveContainer width="100%" height="100%">
          <ComposedChart data={bars} margin={{ top: 20, right: 4, bottom: 0, left: 0 }}>
            <CartesianGrid stroke="#e2e8f0" vertical={false} />
            <XAxis dataKey="label" interval="preserveStartEnd" minTickGap={8} {...axis} />
            <YAxis
              tickFormatter={(v: number) => `${v}`}
              width={36}
              label={{ value: 'kWh', position: 'insideTopLeft', offset: 0, dy: -14, fontSize: 11, fill: '#94a3b8' }}
              {...axis}
            />
            <Tooltip content={<Tip />} cursor={{ fill: '#f1f5f9' }} />
            {STACK.map((s) => (
              <RBar key={s.key} dataKey={s.key} stackId="house" fill={s.color} isAnimationActive={false} />
            ))}
            <Line dataKey="solar" stroke="var(--energy-solar)" strokeWidth={2} dot={{ r: 2.5 }} isAnimationActive={false} connectNulls={false} />
          </ComposedChart>
        </ResponsiveContainer>
      </div>
      <Legend bars />
    </div>
  )
}

'use client'

import { Area, CartesianGrid, ComposedChart, Line, LineChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts'
import type { ChartPoint } from '@/lib/energy/history-chart'
import { berlinTime } from '@/lib/energy/dates'
import { dayDomain, dayTicks } from '@/lib/energy/history-view'
import { formatW } from '@/lib/energy/format'

const axis = { stroke: '#94a3b8', fontSize: 11, tickLine: false }
const hour = (ms: number) => berlinTime(ms).slice(0, 2)

const SERIES = [
  { key: 'fromGrid', name: 'from grid', color: 'var(--energy-grid)' },
  { key: 'fromBattery', name: 'from battery', color: 'var(--energy-battery)' },
  { key: 'fromPv', name: 'from solar', color: 'var(--energy-from-pv)' },
] as const

interface TipProps {
  active?: boolean
  label?: number
  payload?: { payload: ChartPoint }[]
}

function Tip({ active, label, payload }: TipProps) {
  const p = payload?.[0]?.payload
  if (!active || !p || label === undefined) return null
  const house = (p.fromGrid ?? 0) + (p.fromPv ?? 0) + (p.fromBattery ?? 0)
  return (
    <div className="rounded-md border border-slate-200 bg-white px-2 py-1.5 text-xs shadow-sm">
      <div className="mb-1 font-medium text-slate-900">{berlinTime(label)}</div>
      <div className="grid grid-cols-[auto_auto] gap-x-3 tabular-nums text-slate-600">
        <span style={{ color: 'var(--energy-solar)' }}>Solar</span>
        <span className="text-right">{formatW(p.solar)}</span>
        <span className="font-medium text-slate-900">House</span>
        <span className="text-right font-medium text-slate-900">{formatW(house)}</span>
        {SERIES.map((s) => (
          <span key={s.key} className="contents">
            <span style={{ color: s.color }}>{s.name}</span>
            <span className="text-right">{formatW(p[s.key])}</span>
          </span>
        ))}
        <span style={{ color: 'var(--energy-battery)' }}>Battery</span>
        <span className="text-right">{p.soc === null ? '—' : `${Math.round(p.soc)} %`}</span>
      </div>
    </div>
  )
}

export function DayChart({ date, points }: { date: string; points: ChartPoint[] }) {
  const domain = dayDomain(date)
  const ticks = dayTicks(date)
  const xAxis = (hide: boolean) => (
    <XAxis
      dataKey="time"
      type="number"
      scale="time"
      domain={domain}
      ticks={ticks}
      tickFormatter={hour}
      hide={hide}
      {...axis}
    />
  )
  return (
    <div>
      <div className="h-56 sm:h-64" aria-label="Solar production and house supply by source">
        <ResponsiveContainer width="100%" height="100%">
          <ComposedChart data={points} syncId="day" margin={{ top: 20, right: 4, bottom: 0, left: 0 }}>
            <CartesianGrid stroke="#e2e8f0" vertical={false} />
            {xAxis(true)}
            <YAxis
              tickFormatter={(w: number) => (w === 0 ? '0' : `${w / 1000}`)}
              width={36}
              label={{ value: 'kW', position: 'insideTopLeft', offset: 0, dy: -14, fontSize: 11, fill: '#94a3b8' }}
              {...axis}
            />
            <Tooltip content={<Tip />} cursor={{ stroke: '#475569', strokeWidth: 1 }} />
            {SERIES.map((s) => (
              <Area
                key={s.key}
                dataKey={s.key}
                stackId="house"
                type="stepBefore"
                stroke="none"
                fill={s.color}
                fillOpacity={0.8}
                isAnimationActive={false}
                connectNulls={false}
              />
            ))}
            <Line
              dataKey="solar"
              type="stepBefore"
              stroke="var(--energy-solar)"
              strokeWidth={2}
              dot={false}
              isAnimationActive={false}
              connectNulls={false}
            />
          </ComposedChart>
        </ResponsiveContainer>
      </div>
      <div className="h-14" aria-label="Battery charge, percent">
        <ResponsiveContainer width="100%" height="100%">
          <LineChart data={points} syncId="day" margin={{ top: 4, right: 4, bottom: 0, left: 0 }}>
            <CartesianGrid stroke="#e2e8f0" vertical={false} />
            {xAxis(false)}
            <YAxis domain={[0, 100]} ticks={[0, 100]} tickFormatter={(p: number) => `${p}%`} width={36} {...axis} />
            <Tooltip content={() => null} cursor={{ stroke: '#475569', strokeWidth: 1 }} />
            <Line dataKey="soc" type="stepBefore" stroke="var(--energy-battery)" strokeWidth={2} dot={false} isAnimationActive={false} connectNulls={false} />
          </LineChart>
        </ResponsiveContainer>
      </div>
      <Legend />
    </div>
  )
}

export function Legend({ bars = false }: { bars?: boolean }) {
  const items = [
    { name: 'Solar', color: 'var(--energy-solar)', line: true },
    { name: 'House from solar', color: 'var(--energy-from-pv)' },
    { name: 'from battery', color: 'var(--energy-battery)' },
    { name: 'from grid', color: 'var(--energy-grid)' },
    ...(bars ? [] : [{ name: 'Battery %', color: 'var(--energy-battery)', line: true }]),
  ]
  return (
    <ul className="mt-2 flex flex-wrap gap-x-3 gap-y-1 text-xs text-slate-500">
      {items.map((i) => (
        <li key={i.name} className="flex items-center gap-1">
          <span className={i.line ? 'h-0.5 w-3' : 'h-2.5 w-2.5 rounded-sm'} style={{ background: i.color }} aria-hidden />
          {i.name}
        </li>
      ))}
    </ul>
  )
}

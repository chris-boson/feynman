'use client'

import {
  Area,
  CartesianGrid,
  ComposedChart,
  Legend,
  Line,
  LineChart,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from 'recharts'
import type { ChartPoint } from '@/lib/energy/history-chart'
import { berlinTime } from '@/lib/energy/dates'
import { formatW } from '@/lib/energy/format'

const axis = { stroke: 'hsl(var(--muted-foreground))', fontSize: 11, tickLine: false }
const grid = <CartesianGrid stroke="hsl(var(--border))" strokeDasharray="3 3" vertical={false} />
const tooltipStyle = {
  contentStyle: {
    background: 'hsl(var(--popover))',
    border: '1px solid hsl(var(--border))',
    borderRadius: 6,
    color: 'hsl(var(--popover-foreground))',
    fontSize: 12,
  },
  labelFormatter: (ms: number) => berlinTime(ms),
}
const timeAxis = (
  <XAxis dataKey="time" type="number" scale="time" domain={['dataMin', 'dataMax']} tickFormatter={berlinTime} {...axis} />
)

const axisWatts = (w: number) => (w >= 1000 ? `${+(w / 1000).toFixed(1)} kW` : `${w} W`)
const legendText = (name: string) => <span style={{ color: 'hsl(var(--muted-foreground))' }}>{name}</span>

const supply = [
  { key: 'fromGrid', name: 'House from grid', color: 'var(--energy-grid)' },
  { key: 'fromPv', name: 'House from solar', color: 'var(--energy-from-pv)' },
  { key: 'fromBattery', name: 'House from battery', color: 'var(--energy-battery)' },
] as const

// Explicit items because unstroked areas would otherwise get blank legend swatches.
const legendItems = [
  ...supply.map((s) => ({ id: s.key, value: s.name, type: 'square' as const, color: s.color })),
  { id: 'solar', value: 'Solar production', type: 'line' as const, color: 'var(--energy-solar)' },
]

// Power and state of charge have different units, so they get two aligned charts instead of a second y-axis.
export function HistoryChart({ points }: { points: ChartPoint[] }) {
  return (
    <div className="space-y-2">
      <div className="h-64 sm:h-72" aria-label="House supply and solar production, watts">
        <ResponsiveContainer width="100%" height="100%">
          <ComposedChart data={points} margin={{ top: 8, right: 8, bottom: 0, left: 0 }}>
            {grid}
            {timeAxis}
            <YAxis tickFormatter={axisWatts} width={60} {...axis} />
            <Tooltip {...tooltipStyle} formatter={(w: number) => formatW(w)} />
            <Legend wrapperStyle={{ fontSize: 12 }} formatter={legendText} payload={legendItems} />
            {supply.map((s) => (
              <Area
                key={s.key}
                dataKey={s.key}
                name={s.name}
                stackId="house"
                type="stepBefore"
                stroke="none"
                fill={s.color}
                fillOpacity={0.85}
                isAnimationActive={false}
                connectNulls={false}
              />
            ))}
            <Line
              dataKey="solar"
              name="Solar production"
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
      <div className="h-28" aria-label="Battery state of charge, percent">
        <ResponsiveContainer width="100%" height="100%">
          <LineChart data={points} margin={{ top: 4, right: 8, bottom: 0, left: 0 }}>
            {grid}
            {timeAxis}
            <YAxis domain={[0, 100]} ticks={[0, 50, 100]} tickFormatter={(p: number) => `${p} %`} width={60} {...axis} />
            <Tooltip {...tooltipStyle} formatter={(p: number) => `${Math.round(p)} %`} />
            <Line
              dataKey="soc"
              name="Battery charge"
              type="stepBefore"
              stroke="var(--energy-battery)"
              strokeWidth={2}
              dot={false}
              isAnimationActive={false}
              connectNulls={false}
            />
          </LineChart>
        </ResponsiveContainer>
      </div>
    </div>
  )
}

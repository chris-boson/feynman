import type { Flows } from '@/lib/energy/flow'
import { formatPercent, formatW } from '@/lib/energy/format'

type Tone = 'solar' | 'grid' | 'battery' | 'house'

const toneClasses: Record<Tone, string> = {
  solar: 'border-amber-300 dark:border-amber-700',
  grid: 'border-slate-300 dark:border-slate-600',
  battery: 'border-emerald-300 dark:border-emerald-700',
  house: 'border-sky-300 dark:border-sky-700',
}

function Node({
  label,
  value,
  caption,
  tone,
  className,
  children,
}: {
  label: string
  value: string
  caption?: string
  tone: Tone
  className?: string
  children?: React.ReactNode
}) {
  return (
    <div className={`rounded-lg border-2 bg-card p-3 ${toneClasses[tone]} ${className ?? ''}`}>
      <div className="text-xs font-medium uppercase tracking-wide text-muted-foreground">{label}</div>
      <div className="text-xl font-semibold tabular-nums">{value}</div>
      {caption && <div className="text-xs text-muted-foreground">{caption}</div>}
      {children}
    </div>
  )
}

const gridCaption = { import: '→ importing', export: '← exporting', idle: 'idle' } as const
// The battery sits right of the house: discharging flows left into it, charging flows right.
const batteryCaption = { discharging: '← discharging', charging: '→ charging', idle: 'idle' } as const

export function EnergyFlow({ flows }: { flows: Flows | null }) {
  const solarActive = (flows?.solar.w ?? 0) >= 10

  return (
    <section aria-label="Energy flow" className="grid grid-cols-2 gap-3 md:grid-cols-3">
      <Node
        label="Solar"
        value={formatW(flows?.solar.w)}
        caption={flows ? (solarActive ? '↓ producing' : 'idle') : undefined}
        tone="solar"
        className="col-span-2 md:col-span-1 md:col-start-2"
      />
      <Node
        label="Grid"
        value={formatW(flows?.grid.w)}
        caption={flows ? gridCaption[flows.grid.direction] : undefined}
        tone="grid"
        className="md:row-start-2"
      />
      <Node
        label="Battery"
        value={formatW(flows?.battery.w)}
        caption={flows ? `${batteryCaption[flows.battery.direction]} · ${formatPercent(flows.battery.soc)}` : undefined}
        tone="battery"
        className="md:col-start-3 md:row-start-2"
      />
      <Node
        label="House"
        value={formatW(flows?.house.totalW)}
        tone="house"
        className="col-span-2 md:col-span-1 md:col-start-2 md:row-start-2"
      >
        {flows?.house.rodW !== null && flows?.house.rodW !== undefined && (
          <dl className="mt-1 space-y-0.5 text-xs">
            <div className="flex justify-between gap-2">
              <dt className="text-muted-foreground">Heating rod</dt>
              <dd className="tabular-nums">{formatW(flows.house.rodW)}</dd>
            </div>
            <div className="flex justify-between gap-2">
              <dt className="text-muted-foreground">Everything else</dt>
              <dd className="tabular-nums">{formatW(flows.house.otherW)}</dd>
            </div>
            {flows.house.splitAssumed && (
              <p className="text-muted-foreground">Split assumed: house total is taken to include the rod.</p>
            )}
          </dl>
        )}
      </Node>
    </section>
  )
}

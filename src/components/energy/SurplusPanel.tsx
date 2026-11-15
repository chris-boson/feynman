import type { Surplus } from '@/lib/energy/surplus'
import { formatW } from '@/lib/energy/format'

function Bar({ value, target, max, tone }: { value: number; target: number; max: number; tone: 'ok' | 'short' }) {
  const pct = (w: number) => `${Math.min(100, (w / max) * 100)}%`
  return (
    <div className="relative mt-3 h-3 rounded-full bg-slate-100" aria-hidden>
      <div
        className={`absolute inset-y-0 left-0 rounded-full ${tone === 'ok' ? 'bg-emerald-500' : 'bg-amber-400'}`}
        style={{ width: pct(value) }}
      />
      <div className="absolute -inset-y-1 w-0.5 bg-slate-700" style={{ left: pct(target) }} />
    </div>
  )
}

export function SurplusPanel({ surplus }: { surplus: Surplus | null }) {
  if (!surplus || surplus.spareW === null) {
    return (
      <section className="rounded-xl border border-slate-200 bg-white p-4" aria-label="Spare solar for the car">
        <h2 className="text-sm font-medium text-slate-500">Spare solar for the car</h2>
        <p className="mt-1 text-2xl font-semibold text-slate-400">—</p>
      </section>
    )
  }

  const { spareW, minChargeW } = surplus
  const max = Math.max(minChargeW * 1.5, spareW)

  if (surplus.carCharging && surplus.carSunShare !== null) {
    const share = Math.round(surplus.carSunShare * 100)
    return (
      <section className="rounded-xl border border-slate-200 bg-white p-4" aria-label="Spare solar for the car">
        <h2 className="text-sm font-medium text-slate-500">Car charging (est.)</h2>
        <p className="mt-1 text-2xl font-semibold text-slate-900">{share} % on sun</p>
        <p className="text-sm text-slate-600">
          {share >= 100
            ? spareW > 0
              ? `${formatW(spareW)} still spare`
              : 'Fully covered by solar'
            : `About ${formatW((surplus.carW ?? 0) - (surplus.carFromSunW ?? 0))} from grid or battery`}
        </p>
      </section>
    )
  }

  return (
    <section className="rounded-xl border border-slate-200 bg-white p-4" aria-label="Spare solar for the car">
      <h2 className="text-sm font-medium text-slate-500">Spare solar for the car</h2>
      <p className="mt-1 text-2xl font-semibold text-slate-900">{formatW(spareW)}</p>
      <p className={`text-sm ${surplus.enough ? 'font-medium text-emerald-700' : 'text-slate-600'}`}>
        {surplus.enough
          ? `Enough to charge on sun (min. ${formatW(minChargeW)})`
          : spareW === 0
            ? `None. The car needs at least ${formatW(minChargeW)}.`
            : `${formatW(surplus.shortW)} short of the car's ${formatW(minChargeW)} minimum`}
      </p>
      <Bar value={spareW} target={minChargeW} max={max} tone={surplus.enough ? 'ok' : 'short'} />
    </section>
  )
}

import type { Total } from '@/lib/energy/today'
import { formatKWh, formatPercent } from '@/lib/energy/format'

export function TodayRow({ totals }: { totals: Total[] }) {
  return (
    <section aria-label="Today" className="rounded-xl border border-slate-200 bg-white px-4 py-3">
      <h2 className="mb-2 text-sm font-medium text-slate-500">Today</h2>
      {totals.length === 0 ? (
        <p className="text-sm text-slate-400">No totals from the inverter yet.</p>
      ) : (
        <dl className="grid grid-cols-3 gap-x-4 gap-y-2 sm:grid-cols-4 lg:grid-cols-7">
          {totals.map((t) => (
            <div key={t.key}>
              <dt className="text-xs text-slate-500">{t.label}</dt>
              <dd className="text-lg font-semibold tabular-nums text-slate-900">
                {t.unit === '%' ? formatPercent(t.value) : formatKWh(t.value)}
              </dd>
            </div>
          ))}
        </dl>
      )}
    </section>
  )
}

import { formatAge } from '@/lib/energy/format'
import { berlinClock } from '@/lib/energy/dates'
import type { DeviceSnapshot } from '@/lib/integrations/runtime'

export const DEVICE_LABEL: Record<string, string> = { kostal: 'Inverter', mypv: 'Heating rod' }

export function offlineText(device: DeviceSnapshot, now: number): string {
  return `offline since ${berlinClock(device.since, now)}`
}

export function HealthStrip({ devices, live, now }: { devices: DeviceSnapshot[]; live: boolean | null; now: number }) {
  return (
    <ul className="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-slate-500" aria-label="Device health">
      {live === false && <li className="font-medium text-amber-700">server not reachable</li>}
      {devices.map((d) => {
        const label = DEVICE_LABEL[d.id] ?? d.name
        const ok = d.status === 'connected'
        const text = ok
          ? `${label} · ${d.lastUpdate ? `${formatAge(now - Date.parse(d.lastUpdate))} ago` : 'no value yet'}`
          : d.status === 'connecting'
            ? `${label} connecting`
            : `${label} ${offlineText(d, now)}`
        return (
          <li key={d.id} className="flex items-center gap-1.5" title={d.error ?? undefined}>
            <span className={`inline-block h-2 w-2 rounded-full ${ok ? 'bg-emerald-500' : 'bg-slate-300'}`} aria-hidden />
            {text}
          </li>
        )
      })}
    </ul>
  )
}

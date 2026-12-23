/** "8.4 kW" from 1 kW up, "640 W" below; sign dropped (direction is shown separately). */
export function formatW(w: number | null | undefined): string {
  if (w === null || w === undefined) return '—'
  const a = Math.abs(w)
  return a >= 1000 ? `${(Math.round(a / 100) / 10).toFixed(1)} kW` : `${Math.round(a)} W`
}

/** Signed, for values whose sign is the point (an unexpected negative must stay visible). */
export function formatSignedW(w: number | null | undefined): string {
  if (w === null || w === undefined) return '—'
  return `${w < 0 ? '−' : ''}${formatW(w)}`
}

export function formatKWh(wh: number | null | undefined, digits = 1): string {
  if (wh === null || wh === undefined) return '—'
  const kwh = wh / 1000
  return `${kwh < 0 ? '−' : ''}${Math.abs(kwh).toFixed(digits)} kWh`
}

export function formatPercent(p: number | null | undefined): string {
  return p === null || p === undefined ? '—' : `${Math.round(p)} %`
}

export function formatAge(ms: number): string {
  const s = Math.max(0, Math.round(ms / 1000))
  if (s < 60) return `${s} s`
  const m = Math.round(s / 60)
  return m < 60 ? `${m} min` : `${Math.round(m / 60)} h`
}

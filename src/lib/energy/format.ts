export function formatW(w: number | null | undefined): string {
  if (w === null || w === undefined) return '—'
  const a = Math.abs(w)
  return a >= 1000 ? `${(a / 1000).toFixed(2)} kW` : `${Math.round(a)} W`
}

export function formatWh(wh: number | null | undefined): string {
  if (wh === null || wh === undefined) return '—'
  return wh >= 1000 ? `${(wh / 1000).toFixed(2)} kWh` : `${Math.round(wh)} Wh`
}

export function formatPercent(p: number | null | undefined): string {
  return p === null || p === undefined ? '—' : `${Math.round(p)} %`
}

export function formatTemp(c: number | null | undefined): string {
  return c === null || c === undefined ? '—' : `${c.toFixed(1)} °C`
}

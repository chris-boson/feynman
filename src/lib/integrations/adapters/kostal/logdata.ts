import { ErrorCode, IntegrationError } from '../../types'

export interface LogRow {
  t: Date
  pvW: number | null
  /** DC3 P. Positive = discharge, negative = charging (same sign as live battery P). */
  batteryW: number | null
  socPercent: number | null
  // HC1/HC2/HC3 = house consumption from battery/PV/grid: their 5-minute integrals matched
  // Statistic:EnergyHomeBat/HomePv/HomeGrid month-to-date within 0.03 % (checked 2026-11-15).
  homeFromBatteryW: number | null
  homeFromPvW: number | null
  homeFromGridW: number | null
  /** AC1 P + AC2 P + AC3 P: inverter AC output; negative while it charges the battery from the grid. */
  acW: number | null
  /** SH1 P: total house consumption (= Home_P). */
  houseW: number | null
}

export type LogPowerKey = Exclude<keyof LogRow, 't'>

const NOMINAL_INTERVAL_S = 300
const MAX_INTERVAL_S = 1.5 * NOMINAL_INTERVAL_S
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/

function toNumber(raw: string | undefined): number | null {
  if (raw === undefined) return null
  const s = raw.trim()
  if (s === '' || s === '-') return null
  const n = Number(s)
  return Number.isFinite(n) ? n : null
}

export function parseLogData(text: string): LogRow[] {
  const lines = text.split(/\r?\n/)
  const headerIndex = lines.findIndex((l) => l.startsWith('Zeit\t'))
  if (headerIndex === -1) return []

  const columns = lines[headerIndex].split('\t')
  const indexOf = new Map(columns.map((name, i) => [name.trim(), i]))

  const rows: LogRow[] = []
  for (const line of lines.slice(headerIndex + 1)) {
    if (line.trim() === '') continue
    const fields = line.split('\t')
    const get = (name: string) => {
      const i = indexOf.get(name)
      return i === undefined ? null : toNumber(fields[i])
    }

    const zeit = get('Zeit')
    if (zeit === null) continue

    const dc1 = get('DC1 P')
    const dc2 = get('DC2 P')
    const ac = ['AC1 P', 'AC2 P', 'AC3 P'].map(get)
    const row: LogRow = {
      t: new Date(zeit * 1000),
      pvW: dc1 === null && dc2 === null ? null : (dc1 ?? 0) + (dc2 ?? 0),
      batteryW: get('DC3 P'),
      socPercent: get('SOC H'),
      homeFromBatteryW: get('HC1 P'),
      homeFromPvW: get('HC2 P'),
      homeFromGridW: get('HC3 P'),
      acW: ac.every((v) => v === null) ? null : ac.reduce<number>((sum, v) => sum + (v ?? 0), 0),
      houseW: get('SH1 P'),
    }

    // The inverter interleaves two-hourly rows that carry only lifetime counters (total E, HOME E, ...).
    const hasPower = Object.entries(row).some(([k, v]) => k !== 't' && v !== null)
    if (hasPower) rows.push(row)
  }
  return rows
}

export function integrateWh(rows: LogRow[], key: LogPowerKey): number {
  let wh = 0
  for (let i = 1; i < rows.length; i++) {
    const value = rows[i][key]
    if (value === null) continue
    const dt = (rows[i].t.getTime() - rows[i - 1].t.getTime()) / 1000
    if (dt <= 0) continue
    // A row holds the mean power since the previous row (this matched the daily stats; holding it
    // forward did not). After a gap we only know the row's own slot, so we count one nominal
    // interval rather than stretching it across hours we have no data for.
    const seconds = dt > MAX_INTERVAL_S ? NOMINAL_INTERVAL_S : dt
    wh += (value * seconds) / 3600
  }
  return wh
}

export async function fetchLogData(
  host: string,
  sessionId: string,
  begin: string,
  end: string,
  // A 76-day download completed; an 8-month one hit a 504, so callers keep ranges short.
  timeoutMs = 180000
): Promise<string> {
  if (!DATE_RE.test(begin) || !DATE_RE.test(end)) {
    throw new IntegrationError(
      ErrorCode.INVALID_CONFIG,
      'Log dates must be YYYY-MM-DD',
      { recoverable: false }
    )
  }

  let response: Response
  try {
    response = await fetch(`http://${host}/api/v1/logdata/download`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Authorization': `Session ${sessionId}`,
      },
      body: JSON.stringify({ begin, end }),
      signal: AbortSignal.timeout(timeoutMs),
    })
  } catch (err) {
    throw new IntegrationError(
      ErrorCode.NETWORK_ERROR,
      'Could not reach inverter',
      { recoverable: true, cause: err }
    )
  }

  if (response.status === 401) {
    throw new IntegrationError(
      ErrorCode.UNAUTHORIZED,
      'Session expired or invalid',
      { recoverable: true }
    )
  }

  if (!response.ok) {
    throw new IntegrationError(
      ErrorCode.NETWORK_ERROR,
      `Inverter returned HTTP ${response.status}`,
      { recoverable: true }
    )
  }

  return response.text()
}

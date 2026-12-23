const DATE_RE = /^\d{4}-\d{2}-\d{2}$/

export function isValidDate(date: string): boolean {
  if (!DATE_RE.test(date)) return false
  const d = new Date(`${date}T00:00:00Z`)
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === date
}

// The inverter cuts its log at local midnight (Europe/Berlin), so "today" must use the same calendar.
export function berlinDate(at: Date = new Date()): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Berlin' }).format(at)
}

export function shiftDate(date: string, days: number): string {
  const d = new Date(`${date}T12:00:00Z`)
  d.setUTCDate(d.getUTCDate() + days)
  return d.toISOString().slice(0, 10)
}

export function berlinTime(ms: number): string {
  return new Intl.DateTimeFormat('de-DE', { timeZone: 'Europe/Berlin', hour: '2-digit', minute: '2-digit' }).format(ms)
}

/** "14:02" for today (Berlin), "Sat 14:02" within a week, else "12 Nov 14:02". */
export function berlinClock(iso: string, now: number = Date.now()): string {
  const ms = Date.parse(iso)
  const time = berlinTime(ms)
  if (berlinDate(new Date(ms)) === berlinDate(new Date(now))) return time
  const opts: Intl.DateTimeFormatOptions =
    now - ms < 6 * 86400000 ? { weekday: 'short' } : { day: 'numeric', month: 'short' }
  return `${new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/Berlin', ...opts }).format(ms)} ${time}`
}

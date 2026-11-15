import { NextRequest, NextResponse } from 'next/server'
import { getHome } from '@/lib/integrations/server'
import { isValidDate } from '@/lib/energy/dates'

export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'

/** GET /api/energy/days?from=&to=: cached per-day totals (finished days only) and how far back they go. */
export function GET(request: NextRequest) {
  const from = request.nextUrl.searchParams.get('from') ?? '0000-01-01'
  const to = request.nextUrl.searchParams.get('to') ?? '9999-12-31'
  if ((from !== '0000-01-01' && !isValidDate(from)) || (to !== '9999-12-31' && !isValidDate(to))) {
    return NextResponse.json({ error: { code: 'INVALID_DATE', message: 'from/to must be YYYY-MM-DD' } }, { status: 400 })
  }
  const { store, backfill } = getHome()
  const withData = store.totalsBetween('0000-01-01', '9999-12-31').filter((d) => d.rows > 0)
  return NextResponse.json({
    days: withData.filter((d) => d.date >= from && d.date <= to),
    oldest: withData[0]?.date ?? null,
    backfill: backfill.status(),
  })
}

import { NextRequest, NextResponse } from 'next/server'
import { getHome } from '@/lib/integrations/server'
import { berlinDate, isValidDate } from '@/lib/energy/dates'
import { NotConnectedError } from '@/lib/energy/history-service'

export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'

function error(status: number, code: string, message: string) {
  return NextResponse.json({ error: { code, message } }, { status })
}

/** GET /api/energy/history?date=YYYY-MM-DD: one day of the inverter log with its totals (finished days cached). */
export async function GET(request: NextRequest) {
  const date = request.nextUrl.searchParams.get('date') ?? berlinDate()
  if (!isValidDate(date)) return error(400, 'INVALID_DATE', 'date must be YYYY-MM-DD')
  if (date > berlinDate()) return error(400, 'INVALID_DATE', 'date is in the future')
  try {
    return NextResponse.json(await getHome().history().getDay(date))
  } catch (err) {
    if (err instanceof NotConnectedError) return error(503, 'NOT_CONNECTED', 'Inverter is not connected')
    return error(502, 'FETCH_FAILED', 'Could not read the inverter log')
  }
}

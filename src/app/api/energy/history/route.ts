import { NextRequest, NextResponse } from 'next/server'
import { getHome } from '@/lib/integrations/server'
import type { KostalAdapter } from '@/lib/integrations/adapters/kostal'
import { berlinDate, getDayHistory, historyCacheDir, isValidDate } from '@/lib/energy/history'

export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'

function error(status: number, code: string, message: string) {
  return NextResponse.json({ error: { code, message } }, { status })
}

/** GET /api/energy/history?date=YYYY-MM-DD — one day of the inverter log (finished days cached on disk). */
export async function GET(request: NextRequest) {
  const date = request.nextUrl.searchParams.get('date') ?? berlinDate()
  if (!isValidDate(date)) return error(400, 'INVALID_DATE', 'date must be YYYY-MM-DD')
  const today = berlinDate()
  if (date > today) return error(400, 'INVALID_DATE', 'date is in the future')

  const { runtime } = getHome()
  const connected = runtime.snapshot().some((d) => d.id === 'kostal' && d.status === 'connected')
  const adapter = connected ? runtime.adapter<KostalAdapter>('kostal') : null
  try {
    const history = await getDayHistory(date, {
      cacheDir: historyCacheDir(),
      today,
      fetchDay: (day) => {
        if (!adapter) throw new Error('NOT_CONNECTED')
        return adapter.fetchDayLog(day)
      },
    })
    return NextResponse.json(history)
  } catch (err) {
    if (err instanceof Error && err.message === 'NOT_CONNECTED') {
      return error(503, 'NOT_CONNECTED', 'Inverter integration is not connected')
    }
    return error(502, 'FETCH_FAILED', 'Could not read the inverter log')
  }
}

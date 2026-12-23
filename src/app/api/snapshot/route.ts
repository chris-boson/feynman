import { NextResponse } from 'next/server'
import { getHome } from '@/lib/integrations/server'

export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'

/** GET /api/snapshot: latest state of every configured device plus the owner settings. */
export function GET() {
  const { runtime, settings, configError } = getHome()
  return NextResponse.json({ devices: runtime.snapshot(), settings, configError, at: new Date().toISOString() })
}

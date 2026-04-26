import { NextResponse } from 'next/server'
import { AdapterRegistry } from '@/lib/integrations/registry'
// Import to trigger adapter registration
import '@/lib/integrations/adapters'

// Force Node.js runtime for consistency with other integration routes
export const runtime = 'nodejs'

/**
 * GET /api/integrations/adapters
 *
 * List all registered integration adapters.
 */
export async function GET() {
  const adapters = AdapterRegistry.list()

  return NextResponse.json({ adapters })
}

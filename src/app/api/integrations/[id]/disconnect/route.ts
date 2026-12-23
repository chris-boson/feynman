import { NextRequest, NextResponse } from 'next/server'
import { getIntegrationManager } from '@/lib/integrations/runtime'
import { IntegrationError } from '@/lib/integrations/types'

// Force Node.js runtime for file system access in storage
export const runtime = 'nodejs'

interface RouteParams {
  params: Promise<{ id: string }>
}

/**
 * POST /api/integrations/[id]/disconnect
 *
 * Disconnect from an integration.
 */
export async function POST(_request: NextRequest, { params }: RouteParams) {
  try {
    const { id } = await params
    const manager = await getIntegrationManager()
    const instance = await manager.disconnect(id)

    return NextResponse.json({
      status: instance.status,
      message: 'Disconnected successfully',
    })
  } catch (error) {
    if (error instanceof IntegrationError) {
      const status = error.code === 'INSTANCE_NOT_FOUND' ? 404 : 400
      return NextResponse.json({ error: error.toJSON() }, { status })
    }

    return NextResponse.json(
      {
        error: {
          code: 'INTERNAL_ERROR',
          message: 'An unexpected error occurred',
          recoverable: false,
          timestamp: new Date().toISOString(),
        },
      },
      { status: 500 }
    )
  }
}

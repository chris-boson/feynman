import { NextRequest, NextResponse } from 'next/server'
import { IntegrationManager } from '@/lib/integrations/manager'
import { createIntegrationSchema, IntegrationError } from '@/lib/integrations/types'
// Import to trigger adapter registration
import '@/lib/integrations/adapters'

// Force Node.js runtime for file system access in storage
export const runtime = 'nodejs'

/**
 * GET /api/integrations
 *
 * List all integration instances.
 */
export async function GET() {
  const integrations = IntegrationManager.listInstances()
  return NextResponse.json({ integrations })
}

/**
 * POST /api/integrations
 *
 * Create a new integration instance.
 */
export async function POST(request: NextRequest) {
  try {
    const body = await request.json()

    // Validate request body
    const result = createIntegrationSchema.safeParse(body)
    if (!result.success) {
      return NextResponse.json(
        {
          error: {
            code: 'INVALID_CONFIG',
            message: `Invalid request: ${result.error.issues.map((i) => i.message).join(', ')}`,
            recoverable: true,
            timestamp: new Date().toISOString(),
          },
        },
        { status: 400 }
      )
    }

    const { adapterId, displayName, config } = result.data

    const instance = IntegrationManager.createInstance(
      adapterId,
      displayName,
      config
    )

    return NextResponse.json(instance, { status: 201 })
  } catch (error) {
    if (error instanceof IntegrationError) {
      const status = error.code === 'ADAPTER_NOT_FOUND' ? 404 : 400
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

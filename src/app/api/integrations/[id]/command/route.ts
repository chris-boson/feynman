import { NextRequest, NextResponse } from 'next/server'
import { IntegrationManager } from '@/lib/integrations/manager'
import { commandRequestSchema, IntegrationError, ErrorCode } from '@/lib/integrations/types'
// Import to trigger adapter registration
import '@/lib/integrations/adapters'

// Force Node.js runtime for file system access in storage
export const runtime = 'nodejs'

interface RouteParams {
  params: Promise<{ id: string }>
}

/**
 * POST /api/integrations/[id]/command
 *
 * Send a command to an integration.
 *
 * T043: Create command route
 * T044: Implement 5-second timeout per SC-004
 */
export async function POST(request: NextRequest, { params }: RouteParams) {
  try {
    const { id } = await params
    const body = await request.json()

    // Validate request body
    const result = commandRequestSchema.safeParse(body)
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

    const { action, parameters } = result.data

    // T044: 5-second timeout per SC-004
    const commandResult = await IntegrationManager.sendCommand(
      id,
      action,
      parameters,
      5000 // 5 second timeout
    )

    return NextResponse.json(commandResult)
  } catch (error) {
    if (error instanceof IntegrationError) {
      let status = 400

      switch (error.code) {
        case ErrorCode.INSTANCE_NOT_FOUND:
          status = 404
          break
        case ErrorCode.COMMAND_TIMEOUT:
          status = 408
          break
        case ErrorCode.COMMAND_FAILED:
          // Check if it's a capability issue
          if (error.message.includes('does not support')) {
            status = 501
          }
          break
      }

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

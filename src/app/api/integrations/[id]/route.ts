import { NextRequest, NextResponse } from 'next/server'
import { getIntegrationManager } from '@/lib/integrations/runtime'
import { updateIntegrationSchema, IntegrationError } from '@/lib/integrations/types'

// Force Node.js runtime for file system access in storage
export const runtime = 'nodejs'

interface RouteParams {
  params: Promise<{ id: string }>
}

/**
 * GET /api/integrations/[id]
 *
 * Get a single integration instance.
 */
export async function GET(_request: NextRequest, { params }: RouteParams) {
  try {
    const { id } = await params
    const manager = await getIntegrationManager()
    const instance = manager.getInstanceOrThrow(id)
    return NextResponse.json(instance)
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

/**
 * PATCH /api/integrations/[id]
 *
 * Update an integration instance.
 */
export async function PATCH(request: NextRequest, { params }: RouteParams) {
  try {
    const { id } = await params
    const body = await request.json()

    // Validate request body
    const result = updateIntegrationSchema.safeParse(body)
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

    const manager = await getIntegrationManager()
    const instance = manager.updateInstance(id, result.data)
    return NextResponse.json(instance)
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

/**
 * DELETE /api/integrations/[id]
 *
 * Delete an integration instance.
 */
export async function DELETE(_request: NextRequest, { params }: RouteParams) {
  try {
    const { id } = await params

    // Check if exists first to return 404 if not found
    const manager = await getIntegrationManager()
    manager.getInstanceOrThrow(id)
    await manager.deleteInstance(id)

    return new NextResponse(null, { status: 204 })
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

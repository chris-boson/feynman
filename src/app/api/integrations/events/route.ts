import { NextRequest } from 'next/server'
import { IntegrationEventBus } from '@/lib/integrations/events'
import { IntegrationManager } from '@/lib/integrations/manager'
import { IntegrationEvent } from '@/lib/integrations/types'
// Import to trigger adapter registration
import '@/lib/integrations/adapters'

// Force Node.js runtime for file system access in storage
export const runtime = 'nodejs'

/**
 * GET /api/integrations/events
 *
 * Server-Sent Events endpoint for real-time integration updates.
 * Optionally filter by integration IDs via query parameter.
 *
 * T035: Create SSE endpoint consuming from event bus
 * T036: Implement SSE connection management with proper cleanup
 */
export async function GET(request: NextRequest) {
  const searchParams = request.nextUrl.searchParams
  const integrationIdsParam = searchParams.get('integrationIds')

  // Parse integration IDs from comma-separated string
  const integrationIds = integrationIdsParam
    ? integrationIdsParam.split(',').filter(Boolean)
    : []

  // Create a readable stream for SSE
  const stream = new ReadableStream({
    start(controller) {
      const encoder = new TextEncoder()

      // Send initial connection message
      const connectEvent = `event: connected\ndata: ${JSON.stringify({
        message: 'Connected to event stream',
        timestamp: new Date().toISOString(),
        subscribedTo: integrationIds.length > 0 ? integrationIds : 'all',
      })}\n\n`
      controller.enqueue(encoder.encode(connectEvent))

      // T037: Send current state for connected integrations on reconnection
      const sendInitialStates = async () => {
        const instances = IntegrationManager.listInstances()
        const targetInstances = integrationIds.length > 0
          ? instances.filter((i) => integrationIds.includes(i.id))
          : instances

        for (const instance of targetInstances) {
          if (instance.status === 'connected' && instance.currentState) {
            const stateEvent = formatSSEEvent({
              id: `init_${instance.id}`,
              instanceId: instance.id,
              type: 'state_update',
              payload: instance.currentState,
              timestamp: new Date(),
            })
            controller.enqueue(encoder.encode(stateEvent))
          }

          // Also send current connection status
          const statusEvent = formatSSEEvent({
            id: `status_${instance.id}`,
            instanceId: instance.id,
            type: 'connection_changed',
            payload: {
              online: instance.status === 'connected',
              lastUpdated: new Date(),
              status: instance.status,
            },
            timestamp: new Date(),
          })
          controller.enqueue(encoder.encode(statusEvent))
        }
      }

      // Send initial states asynchronously
      sendInitialStates().catch(console.error)

      // Subscribe to events
      const unsubscribe = IntegrationEventBus.subscribeMultiple(
        integrationIds,
        (event: IntegrationEvent) => {
          try {
            const sseEvent = formatSSEEvent(event)
            controller.enqueue(encoder.encode(sseEvent))
          } catch (error) {
            // Client disconnected
            console.error('Error sending SSE event:', error)
          }
        }
      )

      // Set up heartbeat to keep connection alive
      const heartbeatInterval = setInterval(() => {
        try {
          const heartbeat = `: heartbeat ${Date.now()}\n\n`
          controller.enqueue(encoder.encode(heartbeat))
        } catch {
          // Client disconnected, clean up
          clearInterval(heartbeatInterval)
          unsubscribe()
        }
      }, 30000) // Every 30 seconds

      // T036: Handle client disconnect for proper cleanup
      request.signal.addEventListener('abort', () => {
        clearInterval(heartbeatInterval)
        unsubscribe()
        try {
          controller.close()
        } catch {
          // Already closed
        }
      })
    },
  })

  return new Response(stream, {
    headers: {
      'Content-Type': 'text/event-stream',
      'Cache-Control': 'no-cache, no-transform',
      'Connection': 'keep-alive',
      'X-Accel-Buffering': 'no', // Disable nginx buffering
    },
  })
}

/**
 * Format an event for SSE protocol.
 */
function formatSSEEvent(event: IntegrationEvent): string {
  return `event: ${event.type}\ndata: ${JSON.stringify({
    id: event.id,
    instanceId: event.instanceId,
    type: event.type,
    payload: event.payload,
    timestamp: event.timestamp instanceof Date
      ? event.timestamp.toISOString()
      : event.timestamp,
  })}\n\n`
}

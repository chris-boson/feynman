import type { NextRequest } from 'next/server'
import { getHome } from '@/lib/integrations/server'

export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'

const HEARTBEAT_MS = 25000

/** GET /api/stream: SSE. One `snapshot` event on connect, then a `device` event per change. */
export function GET(request: NextRequest) {
  const { runtime, settings, configError } = getHome()
  const encoder = new TextEncoder()

  const stream = new ReadableStream({
    start(controller) {
      const send = (event: string, data: unknown) => {
        try {
          controller.enqueue(encoder.encode(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`))
        } catch {
          cleanup()
        }
      }
      send('snapshot', { devices: runtime.snapshot(), settings, configError })
      const unsubscribe = runtime.subscribe((device) => send('device', device))
      const heartbeat = setInterval(() => send('heartbeat', Date.now()), HEARTBEAT_MS)
      function cleanup() {
        clearInterval(heartbeat)
        unsubscribe()
      }
      request.signal.addEventListener('abort', () => {
        cleanup()
        try {
          controller.close()
        } catch {}
      })
    },
  })

  return new Response(stream, {
    headers: {
      'Content-Type': 'text/event-stream',
      'Cache-Control': 'no-cache, no-transform',
      Connection: 'keep-alive',
    },
  })
}

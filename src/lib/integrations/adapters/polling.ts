import { ConnectionStatus, ErrorCode, IntegrationError, IntegrationState } from '../types'

export interface PollerOptions {
  intervalMs: number
  fetch: () => Promise<IntegrationState>
  onState: (state: IntegrationState) => void
}

export interface Poller {
  start(): void
  stop(): void
  pollNow(): Promise<void>
  readonly status: ConnectionStatus
  readonly consecutiveFailures: number
  readonly lastError: IntegrationError | null
}

// A single failed poll over a flaky repeater is normal; only report an error after about a minute of failures.
const DIAGNOSTIC_WINDOW_MS = 60000

export function createPoller({ intervalMs, fetch, onState }: PollerOptions): Poller {
  const diagnosticThreshold = Math.ceil(DIAGNOSTIC_WINDOW_MS / intervalMs)
  let timer: ReturnType<typeof setInterval> | null = null
  let status: ConnectionStatus = 'connected'
  let consecutiveFailures = 0
  let lastError: IntegrationError | null = null

  async function pollNow(): Promise<void> {
    try {
      const state = await fetch()
      consecutiveFailures = 0
      lastError = null
      status = 'connected'
      onState(state)
    } catch (err) {
      consecutiveFailures++
      status = 'error'
      if (consecutiveFailures >= diagnosticThreshold) {
        lastError =
          err instanceof IntegrationError
            ? err
            : new IntegrationError(ErrorCode.NETWORK_ERROR, String(err), { recoverable: true })
      }
    }
  }

  return {
    start() {
      if (timer !== null) return
      timer = setInterval(() => {
        pollNow().catch(() => {})
      }, intervalMs)
    },
    stop() {
      if (timer !== null) clearInterval(timer)
      timer = null
    },
    pollNow,
    get status() {
      return status
    },
    get consecutiveFailures() {
      return consecutiveFailures
    },
    get lastError() {
      return lastError
    },
  }
}

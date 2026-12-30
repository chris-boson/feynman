import { ErrorCode, IntegrationError } from '../../types'
import { PORSCHE_BASE_HEADERS } from './auth'
import { PORSCHE_API_BASE_URL, type PorscheOverview, type PorscheVehicleSummary } from './types'

const REQUEST_TIMEOUT_MS = 30_000

// Only what the adapter maps. GPS, locks, doors and the rest are deliberately not requested.
export const OVERVIEW_MEASUREMENTS = [
  'BATTERY_LEVEL',
  'E_RANGE',
  'CHARGING_SUMMARY',
  'CHARGING_RATE',
  'CHARGING_SETTINGS',
  'CHARGING_PROFILES',
  'DEPARTURES',
  'DIRECT_CHARGING',
  'HVAC_SUMMARY',
  'GLOBAL_TIMESTAMP',
  'REMOTE_ACCESS_AUTHORIZATION',
  'GLOBAL_PRIVACY_MODE',
] as const

// Listing these with cf= only asks whether the car supports them; nothing is executed.
export const CHARGING_COMMAND_KEYS = [
  'CHARGING_START',
  'CHARGING_STOP',
  'DIRECT_CHARGING_START',
  'DIRECT_CHARGING_STOP',
  'CHARGING_PROFILES_EDIT',
  'CHARGING_SETTINGS_EDIT',
  'DEPARTURES_EDIT',
  'TIMERS_EDIT',
] as const

export interface TokenSource {
  getAccessToken(): Promise<string>
  invalidate(): void
}

function apiError(status: number): IntegrationError {
  if (status === 401 || status === 403) {
    return new IntegrationError(ErrorCode.UNAUTHORIZED, `Porsche API rejected the token (HTTP ${status})`, {
      recoverable: true,
      details: { status },
    })
  }
  const reason =
    status === 429
      ? 'Porsche API is rate limiting requests (HTTP 429)'
      : status === 408
        ? 'Vehicle unavailable (HTTP 408)'
        : status === 405
          ? 'Mobile access is disabled for this vehicle (HTTP 405)'
          : `Porsche API returned HTTP ${status}`
  return new IntegrationError(ErrorCode.NETWORK_ERROR, reason, {
    recoverable: true,
    details: { status },
  })
}

/** Bearer-token transport shared by the read-only client and the target-level control. */
export class PorscheApi {
  private readonly fetchFn: typeof fetch

  constructor(
    private readonly tokens: TokenSource,
    fetchFn?: typeof fetch
  ) {
    this.fetchFn = fetchFn ?? ((...args) => fetch(...args))
  }

  async request(method: 'GET' | 'POST', path: string, body?: unknown): Promise<unknown> {
    let response = await this.send(method, path, body)
    if (response.status === 401) {
      this.tokens.invalidate()
      response = await this.send(method, path, body)
    }
    if (!response.ok) throw apiError(response.status)
    try {
      return await response.json()
    } catch (err) {
      throw new IntegrationError(ErrorCode.NETWORK_ERROR, 'Porsche API returned invalid JSON', {
        recoverable: true,
        cause: err,
      })
    }
  }

  private async send(method: 'GET' | 'POST', path: string, body?: unknown): Promise<Response> {
    const token = await this.tokens.getAccessToken()
    const headers: Record<string, string> = {
      ...PORSCHE_BASE_HEADERS,
      Authorization: `Bearer ${token}`,
    }
    if (body !== undefined) headers['Content-Type'] = 'application/json'
    try {
      return await this.fetchFn(`${PORSCHE_API_BASE_URL}${path}`, {
        method,
        headers,
        body: body === undefined ? undefined : JSON.stringify(body),
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      })
    } catch {
      // The cause carries the URL, which contains the VIN; keep it out of the message.
      throw new IntegrationError(ErrorCode.NETWORK_ERROR, 'Could not reach the Porsche API', { recoverable: true })
    }
  }
}

/**
 * Read-only client for the Porsche Connect app API. It only issues GET requests and never sends wakeUpJob,
 * so every read comes from Porsche's stored copy and does not wake the car.
 */
export class PorscheClient {
  private readonly api: PorscheApi

  constructor(tokens: TokenSource, fetchFn?: typeof fetch) {
    this.api = new PorscheApi(tokens, fetchFn)
  }

  async listVehicles(): Promise<PorscheVehicleSummary[]> {
    const body = await this.api.request('GET', '/connect/v1/vehicles')
    return Array.isArray(body) ? (body as PorscheVehicleSummary[]) : []
  }

  async getStoredOverview(
    vin: string,
    options: {
      measurements?: readonly string[]
      commands?: readonly string[]
    } = {}
  ): Promise<PorscheOverview> {
    const query = new URLSearchParams()
    for (const key of options.measurements ?? OVERVIEW_MEASUREMENTS) query.append('mf', key)
    for (const key of options.commands ?? []) query.append('cf', key)
    const body = await this.api.request('GET', `/connect/v1/vehicles/${encodeURIComponent(vin)}?${query}`)
    return (body && typeof body === 'object' ? body : {}) as PorscheOverview
  }
}

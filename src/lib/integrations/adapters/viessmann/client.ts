import { ErrorCode, IntegrationError } from '../../types'
import {
  VIESSMANN_ENTITIES,
  type EspHomeDomain,
  type EspHomeEntityResponse,
  type ViessmannEntities,
  type ViessmannField,
} from './types'

const REQUEST_TIMEOUT_MS = 5000

// No retry here: a poll is ten requests, so retrying each would stretch a dead bridge to a minute per poll.
// The poller already tolerates single failed polls.
export async function fetchEntity(
  host: string,
  domain: EspHomeDomain,
  name: string
): Promise<EspHomeEntityResponse | null> {
  const url = `http://${host}/${domain}/${encodeURIComponent(name)}`
  let response: Response
  try {
    response = await fetch(url, { method: 'GET', signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS) })
  } catch (err) {
    throw new IntegrationError(ErrorCode.NETWORK_ERROR, 'Could not reach the Optolink bridge', {
      recoverable: true,
      cause: err,
    })
  }
  if (response.status === 404) return null
  if (!response.ok) {
    throw new IntegrationError(
      ErrorCode.NETWORK_ERROR,
      `Optolink bridge returned HTTP ${response.status}`,
      { recoverable: true }
    )
  }
  try {
    return (await response.json()) as EspHomeEntityResponse
  } catch (err) {
    throw new IntegrationError(ErrorCode.NETWORK_ERROR, 'Optolink bridge returned invalid JSON', {
      recoverable: true,
      cause: err,
    })
  }
}

// Sequential on purpose: an ESP's web server handles only a few connections at once.
export async function fetchAllEntities(host: string): Promise<ViessmannEntities> {
  const result = {} as ViessmannEntities
  for (const [field, { domain, name }] of Object.entries(VIESSMANN_ENTITIES)) {
    result[field as ViessmannField] = await fetchEntity(host, domain, name)
  }
  return result
}

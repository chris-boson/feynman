import { ErrorCode, IntegrationError } from '../../types'
import type { MyPvData, MyPvDeviceInfo } from './types'

const REQUEST_TIMEOUT_MS = 5000

async function getJsonOnce(url: string): Promise<unknown> {
  let response: Response
  try {
    response = await fetch(url, { method: 'GET', signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS) })
  } catch (err) {
    throw new IntegrationError(ErrorCode.NETWORK_ERROR, 'Could not reach heating rod', {
      recoverable: true,
      cause: err,
    })
  }
  if (!response.ok) {
    throw new IntegrationError(ErrorCode.NETWORK_ERROR, `Heating rod returned HTTP ${response.status}`, {
      recoverable: true,
    })
  }
  try {
    return await response.json()
  } catch (err) {
    throw new IntegrationError(ErrorCode.NETWORK_ERROR, 'Heating rod returned invalid JSON', {
      recoverable: true,
      cause: err,
    })
  }
}

// The rod sits behind a Wi-Fi repeater that drops the odd request; one immediate retry absorbs that.
async function getJson(host: string, path: string): Promise<unknown> {
  const url = `http://${host}${path}`
  try {
    return await getJsonOnce(url)
  } catch {
    return getJsonOnce(url)
  }
}

export async function fetchMyPvDeviceInfo(host: string): Promise<MyPvDeviceInfo> {
  return (await getJson(host, '/mypv_dev.jsn')) as MyPvDeviceInfo
}

export async function fetchMyPvData(host: string): Promise<MyPvData> {
  return (await getJson(host, '/data.jsn')) as MyPvData
}

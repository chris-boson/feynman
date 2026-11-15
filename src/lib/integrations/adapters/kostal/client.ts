import { ErrorCode, IntegrationError } from '../../types'

export interface ProcessDataModule {
  moduleid: string
  processdataids: string[]
}

export interface ProcessDataField {
  id: string
  value: number
}

export interface ProcessDataResponse {
  moduleid: string
  processdata: ProcessDataField[]
}

const REQUEST_TIMEOUT_MS = 15000

export async function fetchProcessData(
  host: string,
  sessionId: string,
  modules: ProcessDataModule[]
): Promise<ProcessDataResponse[]> {
  let response: Response
  try {
    response = await fetch(`http://${host}/api/v1/processdata`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Authorization': `Session ${sessionId}`,
      },
      body: JSON.stringify(modules),
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    })
  } catch (err) {
    throw new IntegrationError(
      ErrorCode.NETWORK_ERROR,
      'Could not reach inverter',
      { recoverable: true, cause: err }
    )
  }

  if (response.status === 401) {
    throw new IntegrationError(
      ErrorCode.UNAUTHORIZED,
      'Session expired or invalid',
      { recoverable: true }
    )
  }

  if (!response.ok) {
    throw new IntegrationError(
      ErrorCode.NETWORK_ERROR,
      `Inverter returned HTTP ${response.status}`,
      { recoverable: true }
    )
  }

  return response.json() as Promise<ProcessDataResponse[]>
}

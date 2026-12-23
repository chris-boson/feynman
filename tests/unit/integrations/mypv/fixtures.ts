// Trimmed copies of real responses from the AC ELWA-E (2026-11-15). Only mapped fields are kept;
// the serial number, network addresses and the device's local clock are removed.
export const REAL_DEVICE_INFO = {
  device: 'AC ELWA-E',
  number: 1,
  fwversion: '00206.02',
}

export const REAL_DATA = {
  device: 'AC ELWA-E',
  fwversion: '00206.02',
  status: 3,
  power: 0,
  boostpower: 0,
  temp1: 600,
  ww1target: 747,
  boostactive: 0,
  ctrlstate: 'Conn. to Adj.Modbus P=-31',
  blockactive: 0,
  surplus: -31,
}

export const TEST_HOST = 'heating-rod.local'

export function jsonResponse(body: unknown, init: { status?: number } = {}): Response {
  const status = init.status ?? 200
  return {
    ok: status >= 200 && status < 300,
    status,
    json: async () => body,
  } as Response
}

export function brokenJsonResponse(): Response {
  return {
    ok: true,
    status: 200,
    json: async () => {
      throw new SyntaxError('Unexpected end of JSON input')
    },
  } as unknown as Response
}

// Routes the two read-only endpoints to fixtures; anything else fails the test loudly.
export function deviceFetch(overrides: { info?: unknown; data?: unknown } = {}) {
  return async (url: string | URL | Request): Promise<Response> => {
    const href = String(url)
    if (href.endsWith('/mypv_dev.jsn')) return jsonResponse(overrides.info ?? REAL_DEVICE_INFO)
    if (href.endsWith('/data.jsn')) return jsonResponse(overrides.data ?? REAL_DATA)
    throw new Error(`Unexpected request in test: ${href}`)
  }
}

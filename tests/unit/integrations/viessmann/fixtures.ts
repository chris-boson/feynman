// Response shapes follow ESPHome's documented web_server REST examples (https://esphome.io/web-api/):
//   sensor        {"id": "sensor/Outside Temperature", "state": "19.8 °C", "value": 19.76666}
//   binary_sensor {"id": "binary_sensor/Living Room Status", "state": "ON", "value": true}
// The text_sensor shape (id, value, state) is not documented there; it is read from ESPHome's
// web_server.cpp (text_sensor_json_). Values are invented: nothing here comes from the owner's boiler.
export const TEST_HOST = 'viessmann-bridge.local'

export const SAMPLE_ENTITIES: Record<string, unknown> = {
  'sensor/boiler_temperature': { id: 'sensor/boiler_temperature', state: '58.3 °C', value: 58.3 },
  'sensor/hot_water_temperature': { id: 'sensor/hot_water_temperature', state: '49.6 °C', value: 49.6 },
  'sensor/outside_temperature': { id: 'sensor/outside_temperature', state: '4.2 °C', value: 4.2 },
  'binary_sensor/burner_active': { id: 'binary_sensor/burner_active', state: 'ON', value: true },
  'sensor/burner_modulation': { id: 'sensor/burner_modulation', state: '38 %', value: 38 },
  'sensor/burner_hours': { id: 'sensor/burner_hours', state: '23514 h', value: 23514 },
  'sensor/burner_starts': { id: 'sensor/burner_starts', state: '61207', value: 61207 },
  'text_sensor/operating_mode': {
    id: 'text_sensor/operating_mode',
    state: 'heating_and_dhw',
    value: 'heating_and_dhw',
  },
  'sensor/heating_flow_temperature': {
    id: 'sensor/heating_flow_temperature',
    state: '41.0 °C',
    value: 41.0,
  },
  'binary_sensor/heating_pump_active': {
    id: 'binary_sensor/heating_pump_active',
    state: 'OFF',
    value: false,
  },
}

export const ENTITY_PATHS = Object.keys(SAMPLE_ENTITIES)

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

// Serves the entity fixtures; an entity mapped to undefined answers 404. ESPHome's handle_sensor_request does
// this for unknown sensors; the same for binary_sensor and text_sensor is assumed.
export function bridgeFetch(overrides: Record<string, unknown> = {}) {
  const entities = { ...SAMPLE_ENTITIES, ...overrides }
  return async (url: string | URL | Request): Promise<Response> => {
    const href = String(url)
    const prefix = `http://${TEST_HOST}/`
    if (!href.startsWith(prefix)) throw new Error(`Unexpected request in test: ${href}`)
    const path = href.slice(prefix.length)
    if (!(path in entities)) throw new Error(`Unexpected request in test: ${href}`)
    const body = entities[path]
    return body === undefined ? jsonResponse({}, { status: 404 }) : jsonResponse(body)
  }
}

export function allMissing(): Record<string, undefined> {
  return Object.fromEntries(ENTITY_PATHS.map((path) => [path, undefined]))
}

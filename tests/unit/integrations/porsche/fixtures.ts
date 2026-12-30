import { vi } from 'vitest'

// Placeholders only. Response shapes follow pyporscheconnectapi 0.2.11 (vehicle.py, oauth2.py) and the
// Taycan payloads quoted in CJNE/ha-porscheconnect#313; none of this was read from the owner's car.
export const TEST_EMAIL = 'owner@example.invalid'
export const TEST_PASSWORD = 'placeholder-password-123'
export const PLACEHOLDER_VIN = 'WP0ZZZY1TEST00000'
export const OTHER_VIN = 'WP0ZZZY1TEST00001'
export const ACCESS_TOKEN = 'access-token-placeholder-1'
export const REFRESHED_ACCESS_TOKEN = 'access-token-placeholder-2'
export const REFRESH_TOKEN = 'refresh-token-placeholder-1'
export const AUTH_CODE = 'auth-code-placeholder'
export const LOGIN_STATE = 'login-state-placeholder'

export const VEHICLE_LIST = [
  {
    vin: PLACEHOLDER_VIN,
    modelName: 'Taycan 4S',
    customName: 'PLACEHOLDER NAME',
    modelType: { year: '2021', engine: 'BEV' },
  },
]

const m = (key: string, value: Record<string, unknown>) => ({
  key,
  status: { isEnabled: true },
  value,
})

// Newer payload generation: active target SoC in CHARGING_SUMMARY.targetSoC, power in CHARGING_RATE (kW).
export const OVERVIEW_DIRECT_CHARGING = {
  vin: PLACEHOLDER_VIN,
  modelName: 'Taycan 4S',
  customName: 'PLACEHOLDER NAME',
  modelType: { year: '2021', engine: 'BEV' },
  measurements: [
    m('BATTERY_LEVEL', { percent: 64 }),
    m('E_RANGE', { kilometers: 251 }),
    m('CHARGING_SUMMARY', {
      lastModified: '2026-11-15T12:58:00Z',
      status: 'CHARGING',
      mode: 'DIRECT',
      targetSoC: 80,
      targetDateTimeWithOffset: '2026-11-15T18:30:00.000+01:00',
    }),
    m('CHARGING_RATE', {
      lastModified: '2026-11-15T12:58:00Z',
      chargingPower: 10.8,
      chargingRate: 0.9,
    }),
    m('HVAC_SUMMARY', { status: 'OFF', targetTemperature: 293.15 }),
    m('GLOBAL_TIMESTAMP', { timestamp: '2026-11-15T13:02:11Z' }),
    m('REMOTE_ACCESS_AUTHORIZATION', { isEnabled: true }),
    m('GLOBAL_PRIVACY_MODE', { isEnabled: false }),
    { key: 'GPS_LOCATION', status: { isEnabled: false } },
  ],
}

// Older payload generation: charging profiles, target SoC inside the active profile.
export const OVERVIEW_PROFILE_UNPLUGGED = {
  vin: PLACEHOLDER_VIN,
  modelName: 'Taycan 4S',
  modelType: { year: '2021', engine: 'BEV' },
  measurements: [
    m('BATTERY_LEVEL', { percent: 41 }),
    m('E_RANGE', { kilometers: 160 }),
    m('CHARGING_SUMMARY', {
      status: 'NOT_PLUGGED',
      mode: 'PROFILE',
      chargingProfile: { minSoC: 30 },
    }),
    m('CHARGING_PROFILES', {
      list: [
        { id: 4, isEnabled: false, minSoc: 25 },
        { id: 5, isEnabled: true, minSoc: 30 },
      ],
    }),
    m('HVAC_SUMMARY', { status: 'HEATING', targetTemperature: 294.15 }),
  ],
}

export interface RecordedRequest {
  method: string
  url: URL
  headers: Headers
  body: URLSearchParams | null
}

export const CAPTCHA_IMAGE = 'data:image/svg+xml;base64,PHN2Zy8+'

const loginPage = (context: unknown) =>
  `<html><script>JSON.parse(atob("${Buffer.from(JSON.stringify(context)).toString('base64')}"))</script></html>`

export interface FakePorscheOptions {
  identifierStatus?: number
  passwordStatus?: number
  authorizeStatus?: number
  existingSession?: boolean
  passkeyEnrollment?: boolean
  captchaAnswer?: string
  refreshStatus?: number
  refreshOmitsRefreshToken?: boolean
  apiStatus?: (req: RecordedRequest, callIndex: number) => number | undefined
  vehicles?: unknown[]
  overview?: unknown
  expiresIn?: number
}

function redirect(location: string, cookies: string[] = []): Response {
  const headers = new Headers({ location })
  for (const c of cookies) headers.append('set-cookie', c)
  return new Response(null, { status: 302, headers })
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  })
}

/** A fake identity.porsche.com + api.ppa.porsche.com that records every request. */
export function fakePorsche(opts: FakePorscheOptions = {}) {
  const requests: RecordedRequest[] = []
  let apiCalls = 0

  const fetchMock = vi.fn(async (input: string | URL, init: RequestInit = {}) => {
    const url = new URL(String(input))
    const method = (init.method ?? 'GET').toUpperCase()
    const headers = new Headers(init.headers)
    const body = typeof init.body === 'string' ? new URLSearchParams(init.body) : null
    const req = { method, url, headers, body }
    requests.push(req)

    if (url.host === 'identity.porsche.com') {
      if (method === 'GET' && url.pathname === '/authorize') {
        if (opts.authorizeStatus)
          return new Response('<html>error</html>', {
            status: opts.authorizeStatus,
          })
        if (opts.existingSession)
          return redirect(`https://security.porsche.com/auth/en-GB/app/callback?code=${AUTH_CODE}`)
        return redirect(`/u/login/identifier?state=${LOGIN_STATE}`, [
          'auth0=session-cookie; Path=/; Secure; HttpOnly',
          'did=device-cookie; Path=/; Secure',
        ])
      }
      if (method === 'POST' && url.pathname === '/u/login/identifier') {
        if (opts.captchaAnswer && body?.get('captcha') !== opts.captchaAnswer) {
          return new Response(loginPage({ screen: { captcha: { image: CAPTCHA_IMAGE } } }), { status: 400 })
        }
        if (opts.identifierStatus)
          return new Response('<html>captcha</html>', {
            status: opts.identifierStatus,
          })
        return redirect(`/u/login/password?state=${LOGIN_STATE}`)
      }
      if (method === 'POST' && url.pathname === '/u/login/password') {
        if (opts.passwordStatus)
          return new Response('<html>nope</html>', {
            status: opts.passwordStatus,
          })
        return redirect(`/authorize/resume?state=${LOGIN_STATE}`, ['auth0=session-cookie-2; Path=/; Secure'])
      }
      if (method === 'GET' && url.pathname === '/authorize/resume') {
        if (opts.passkeyEnrollment) return redirect(`/u/passkey-enrollment?state=${LOGIN_STATE}`)
        return redirect(`https://security.porsche.com/auth/en-GB/app/callback?code=${AUTH_CODE}&state=x`)
      }
      if (method === 'GET' && url.pathname === '/u/passkey-enrollment') {
        return new Response(
          loginPage({
            transaction: { state: 'passkey-state' },
            untrustedData: { submittedFormData: { kept: 1 } },
          }),
          { status: 200 }
        )
      }
      if (method === 'POST' && url.pathname === '/u/passkey-enrollment') {
        return redirect(`https://security.porsche.com/auth/en-GB/app/callback?code=${AUTH_CODE}&state=x`)
      }
      if (method === 'POST' && url.pathname === '/oauth/token') {
        const grant = body?.get('grant_type')
        if (grant === 'refresh_token') {
          if (opts.refreshStatus) return json({ error: 'invalid_grant' }, opts.refreshStatus)
          return json({
            access_token: REFRESHED_ACCESS_TOKEN,
            ...(opts.refreshOmitsRefreshToken ? {} : { refresh_token: 'refresh-token-placeholder-2' }),
            expires_in: opts.expiresIn ?? 3600,
            token_type: 'Bearer',
          })
        }
        return json({
          access_token: ACCESS_TOKEN,
          refresh_token: REFRESH_TOKEN,
          id_token: 'id-token-placeholder',
          expires_in: opts.expiresIn ?? 3600,
          token_type: 'Bearer',
        })
      }
    }

    if (url.host === 'api.ppa.porsche.com' && method === 'GET') {
      const status = opts.apiStatus?.(req, apiCalls++)
      if (status && status !== 200) return json({ errorCode: 'X', vin: PLACEHOLDER_VIN }, status)
      if (url.pathname === '/app/connect/v1/vehicles') return json(opts.vehicles ?? VEHICLE_LIST)
      if (url.pathname.startsWith('/app/connect/v1/vehicles/')) return json(opts.overview ?? OVERVIEW_DIRECT_CHARGING)
    }

    throw new Error(`Unexpected request in test: ${method} ${url.host}${url.pathname}`)
  })

  const count = (method: string, host: string, pathname: string) =>
    requests.filter((r) => r.method === method && r.url.host === host && r.url.pathname === pathname).length

  return { fetchMock, requests, count }
}

export const noSleep = async () => {}

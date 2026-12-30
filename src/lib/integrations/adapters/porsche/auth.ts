import { createHash, randomBytes } from 'crypto'
import { ErrorCode, IntegrationError } from '../../types'
import {
  PORSCHE_AUDIENCE,
  PORSCHE_AUTHORIZE_URL,
  PORSCHE_AUTH_HOST,
  PORSCHE_CLIENT_ID,
  PORSCHE_REDIRECT_URI,
  PORSCHE_SCOPES,
  PORSCHE_TOKEN_URL,
  PORSCHE_USER_AGENT,
  PORSCHE_X_CLIENT_ID,
  type PorscheCredentials,
  type PorscheLoginBlockReason,
  type PorscheTokenInfo,
} from './types'

const REQUEST_TIMEOUT_MS = 30_000
const MAX_RESUME_REDIRECTS = 10
const REFRESH_LEEWAY_MS = 60_000
// pyporscheconnectapi waits this long between the password step and the resume; without it Auth0
// has been seen to return the login page again.
const RESUME_DELAY_MS = 2500
const PASSKEY_ENROLLMENT_PATH = '/u/passkey-enrollment'

// The Porsche API advertises zstd but has sent bodies that are not valid zstd (ha-porscheconnect#453).
export const PORSCHE_BASE_HEADERS: Record<string, string> = {
  'User-Agent': PORSCHE_USER_AGENT,
  'X-Client-ID': PORSCHE_X_CLIENT_ID,
  'Accept-Encoding': 'gzip, deflate',
}

const BLOCK_MESSAGES: Record<PorscheLoginBlockReason, string> = {
  captcha_required:
    'Porsche login asks for a captcha. Sign in once at porsche.com or in the My Porsche app, wait a while, then reconnect.',
  wrong_credentials: 'Porsche login rejected the e-mail or password.',
  account_locked: 'Porsche reports the account as locked. Unlock it at porsche.com before reconnecting.',
  passkey_enrollment:
    'Porsche login stopped at the passkey enrolment screen. Answer it once at porsche.com or in the My Porsche app, then reconnect.',
  login_flow_changed:
    'Porsche login responded unexpectedly; the login flow has probably changed. Compare with pyporscheconnectapi.',
}

export function buildPkcePair(): { verifier: string; challenge: string } {
  const verifier = randomBytes(48).toString('base64url')
  const challenge = createHash('sha256').update(verifier).digest('base64url')
  return { verifier, challenge }
}

function loginBlocked(reason: PorscheLoginBlockReason): IntegrationError {
  return new IntegrationError(ErrorCode.UNAUTHORIZED, BLOCK_MESSAGES[reason], {
    recoverable: false,
    details: { reason },
  })
}

function networkError(message: string, cause?: unknown): IntegrationError {
  return new IntegrationError(ErrorCode.NETWORK_ERROR, message, {
    recoverable: true,
    cause,
  })
}

// Node's fetch has no cookie jar, and Auth0 ties the identifier, password and resume steps to its session cookies.
class CookieJar {
  private cookies = new Map<string, string>()

  store(response: Response): void {
    const setCookies = typeof response.headers.getSetCookie === 'function' ? response.headers.getSetCookie() : []
    for (const line of setCookies) {
      const pair = line.split(';', 1)[0]
      const eq = pair.indexOf('=')
      if (eq > 0) this.cookies.set(pair.slice(0, eq).trim(), pair.slice(eq + 1).trim())
    }
  }

  header(): string | null {
    if (this.cookies.size === 0) return null
    return Array.from(this.cookies, ([k, v]) => `${k}=${v}`).join('; ')
  }
}

interface TokenResponse {
  access_token?: unknown
  refresh_token?: unknown
  expires_in?: unknown
}

interface StoredToken {
  accessToken: string
  refreshToken: string | null
  expiresAt: number
  expiresInSeconds: number
}

export interface PorscheSessionOptions extends PorscheCredentials {
  fetch?: typeof fetch
  sleep?: (ms: number) => Promise<void>
  now?: () => number
  /** Shows Porsche's captcha image (a data URI) to the account owner and returns what they typed. */
  solveCaptcha?: (image: string) => Promise<string | null>
  /** Asks the account owner whether to skip Porsche's optional passkey set-up screen. */
  confirmSkipPasskey?: () => Promise<boolean>
}

interface UniversalLoginContext {
  screen?: { captcha?: { image?: unknown } }
  transaction?: { state?: unknown }
  untrustedData?: { submittedFormData?: Record<string, unknown> | null }
}

// Auth0 embeds the login page's data as base64 JSON in an inline script.
function universalLoginContext(html: string): UniversalLoginContext | null {
  const encoded = /atob\("([A-Za-z0-9+/=]+)"/.exec(html)?.[1]
  if (!encoded) return null
  try {
    return JSON.parse(Buffer.from(encoded, 'base64').toString('utf8')) as UniversalLoginContext
  } catch {
    return null
  }
}

export function captchaImage(html: string): string | null {
  const image = universalLoginContext(html)?.screen?.captcha?.image
  if (typeof image === 'string' && image.startsWith('data:image/')) return image
  return /data:image\/svg[^"'\s>]+/.exec(html)?.[0] ?? null
}

/**
 * Holds the Porsche ID login in memory only. Nothing here is written to disk, so every process start is a full login.
 */
export class PorscheSession {
  private readonly credentials: PorscheCredentials
  private readonly fetchFn: typeof fetch
  private readonly sleep: (ms: number) => Promise<void>
  private readonly now: () => number
  private readonly solveCaptcha: PorscheSessionOptions['solveCaptcha']
  private readonly confirmSkipPasskey: PorscheSessionOptions['confirmSkipPasskey']
  private token: StoredToken | null = null
  private forceRefresh = false
  private inFlight: Promise<string> | null = null
  private blocked: IntegrationError | null = null

  constructor(options: PorscheSessionOptions) {
    this.credentials = { email: options.email, password: options.password }
    this.fetchFn = options.fetch ?? ((...args) => fetch(...args))
    this.sleep = options.sleep ?? ((ms) => new Promise((resolve) => setTimeout(resolve, ms)))
    this.now = options.now ?? Date.now
    this.solveCaptcha = options.solveCaptcha
    this.confirmSkipPasskey = options.confirmSkipPasskey
  }

  get blockedReason(): PorscheLoginBlockReason | null {
    return (this.blocked?.details?.reason as PorscheLoginBlockReason | undefined) ?? null
  }

  tokenInfo(): PorscheTokenInfo | null {
    if (!this.token) return null
    return {
      expiresInSeconds: this.token.expiresInSeconds,
      hasRefreshToken: this.token.refreshToken !== null,
    }
  }

  /** Call after the API answered 401 so the next getAccessToken() refreshes instead of reusing the token. */
  invalidate(): void {
    this.forceRefresh = true
  }

  async getAccessToken(): Promise<string> {
    if (this.blocked) throw this.blocked
    if (this.token && !this.forceRefresh && this.token.expiresAt - REFRESH_LEEWAY_MS > this.now()) {
      return this.token.accessToken
    }
    if (!this.inFlight) {
      this.inFlight = this.obtainToken().finally(() => {
        this.inFlight = null
      })
    }
    return this.inFlight
  }

  private async obtainToken(): Promise<string> {
    try {
      if (this.token?.refreshToken) {
        const refreshed = await this.refresh(this.token.refreshToken)
        if (refreshed) return this.accept(refreshed, this.token.refreshToken)
      }
      this.token = null
      const code = await this.fetchAuthorizationCode()
      return this.accept(await this.exchangeCode(code.code, code.verifier), null)
    } catch (err) {
      if (err instanceof IntegrationError && err.code === ErrorCode.UNAUTHORIZED && !err.recoverable) {
        this.blocked = err
      }
      throw err
    } finally {
      this.forceRefresh = false
    }
  }

  private accept(response: TokenResponse, previousRefreshToken: string | null): string {
    const accessToken = typeof response.access_token === 'string' ? response.access_token : null
    if (!accessToken) throw loginBlocked('login_flow_changed')
    const expiresIn = typeof response.expires_in === 'number' && response.expires_in > 0 ? response.expires_in : 0
    const refreshToken = typeof response.refresh_token === 'string' ? response.refresh_token : previousRefreshToken
    this.token = {
      accessToken,
      refreshToken,
      expiresAt: this.now() + expiresIn * 1000,
      expiresInSeconds: expiresIn,
    }
    return accessToken
  }

  private async request(url: string, init: RequestInit & { form?: Record<string, string> }, jar?: CookieJar) {
    const headers: Record<string, string> = { ...PORSCHE_BASE_HEADERS }
    const cookie = jar?.header()
    if (cookie) headers.Cookie = cookie
    let body: string | undefined
    if (init.form) {
      headers['Content-Type'] = 'application/x-www-form-urlencoded'
      body = new URLSearchParams(init.form).toString()
    }
    let response: Response
    try {
      response = await this.fetchFn(url, {
        method: init.method ?? 'GET',
        headers,
        body,
        redirect: 'manual',
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      })
    } catch (err) {
      throw networkError('Could not reach the Porsche login service', err)
    }
    jar?.store(response)
    if (response.status === 423) throw loginBlocked('account_locked')
    if (response.status === 429) throw networkError('Porsche login is rate limiting requests (HTTP 429)')
    if (response.status >= 500) throw networkError(`Porsche login returned HTTP ${response.status}`)
    return response
  }

  private async fetchAuthorizationCode(): Promise<{
    code: string
    verifier: string
  }> {
    const jar = new CookieJar()
    const { verifier, challenge } = buildPkcePair()
    const authorize = new URL(PORSCHE_AUTHORIZE_URL)
    authorize.search = new URLSearchParams({
      response_type: 'code',
      client_id: PORSCHE_CLIENT_ID,
      redirect_uri: PORSCHE_REDIRECT_URI,
      audience: PORSCHE_AUDIENCE,
      scope: PORSCHE_SCOPES.join(' '),
      code_challenge: challenge,
      code_challenge_method: 'S256',
      state: randomBytes(16).toString('base64url'),
    }).toString()

    const first = await this.request(authorize.toString(), {}, jar)
    const firstLocation = redirectTarget(first)
    if (!firstLocation) throw loginBlocked('login_flow_changed')
    const existingCode = firstLocation.searchParams.get('code')
    if (existingCode) return { code: existingCode, verifier }

    const state = firstLocation.searchParams.get('state')
    if (!state) throw loginBlocked('login_flow_changed')

    const resume = await this.loginWithIdentifier(state, jar)
    await this.sleep(RESUME_DELAY_MS)
    return { code: await this.followResume(resume, jar), verifier }
  }

  private async loginWithIdentifier(state: string, jar: CookieJar): Promise<URL> {
    const query = `?${new URLSearchParams({ state })}`
    const submitIdentifier = (captcha?: string) =>
      this.request(
        `https://${PORSCHE_AUTH_HOST}/u/login/identifier${query}`,
        {
          method: 'POST',
          form: {
            state,
            username: this.credentials.email,
            'js-available': 'true',
            'webauthn-available': 'false',
            'is-brave': 'false',
            'webauthn-platform-available': 'false',
            action: 'default',
            ...(captcha ? { captcha } : {}),
          },
        },
        jar
      )
    let identifier = await submitIdentifier()
    if (identifier.status === 400 && this.solveCaptcha) {
      const image = captchaImage(await identifier.text())
      const answer = image ? (await this.solveCaptcha(image))?.trim() : null
      if (answer) identifier = await submitIdentifier(answer)
    }
    if (identifier.status === 401) throw loginBlocked('wrong_credentials')
    // Auth0 answers 400 with a captcha page. Only the owner solves it, and only one attempt per login.
    if (identifier.status === 400) throw loginBlocked('captcha_required')
    if (identifier.status >= 400) throw loginBlocked('login_flow_changed')

    const password = await this.request(
      `https://${PORSCHE_AUTH_HOST}/u/login/password${query}`,
      {
        method: 'POST',
        form: {
          state,
          username: this.credentials.email,
          password: this.credentials.password,
          action: 'default',
        },
      },
      jar
    )
    if (password.status === 400 || password.status === 401) throw loginBlocked('wrong_credentials')
    const resume = redirectTarget(password)
    if (!resume) throw loginBlocked('login_flow_changed')
    return resume
  }

  private async followResume(start: URL, jar: CookieJar): Promise<string> {
    let current = start
    for (let i = 0; i < MAX_RESUME_REDIRECTS; i++) {
      const code = current.searchParams.get('code')
      if (code) return code
      // The final hop goes to the app's callback URL; it carries the code and must never be requested.
      if (current.host !== PORSCHE_AUTH_HOST) throw loginBlocked('login_flow_changed')

      const response = await this.request(current.toString(), {}, jar)
      const next = redirectTarget(response)
      if (next) {
        current = next
        continue
      }
      if (response.status === 200 && current.pathname.startsWith(PASSKEY_ENROLLMENT_PATH)) {
        current = await this.skipPasskeyEnrollment(current, await response.text(), jar)
        continue
      }
      throw loginBlocked('login_flow_changed')
    }
    throw loginBlocked('login_flow_changed')
  }

  // Skipping submits a choice on the account, so it only happens when the owner says so.
  private async skipPasskeyEnrollment(url: URL, html: string, jar: CookieJar): Promise<URL> {
    const context = universalLoginContext(html)
    const state = context?.transaction?.state
    if (typeof state !== 'string' || !(await this.confirmSkipPasskey?.())) throw loginBlocked('passkey_enrollment')
    const submitted = Object.entries(context?.untrustedData?.submittedFormData ?? {}).map(([k, v]) => [k, String(v)])
    const response = await this.request(
      url.toString(),
      {
        method: 'POST',
        form: {
          ...Object.fromEntries(submitted),
          state,
          action: 'abort-passkey-enrollment',
          'acul-sdk': '@auth0/auth0-acul-js@1.2.0',
        },
      },
      jar
    )
    const next = redirectTarget(response)
    if (!next) throw loginBlocked('passkey_enrollment')
    return next
  }

  private async exchangeCode(code: string, verifier: string): Promise<TokenResponse> {
    const response = await this.request(PORSCHE_TOKEN_URL, {
      method: 'POST',
      form: {
        client_id: PORSCHE_CLIENT_ID,
        grant_type: 'authorization_code',
        code,
        redirect_uri: PORSCHE_REDIRECT_URI,
        code_verifier: verifier,
      },
    })
    if (!response.ok) throw loginBlocked('login_flow_changed')
    return readJson(response)
  }

  /** Returns null when the refresh token is no longer accepted, so the caller falls back to a full login. */
  private async refresh(refreshToken: string): Promise<TokenResponse | null> {
    const response = await this.request(PORSCHE_TOKEN_URL, {
      method: 'POST',
      form: {
        client_id: PORSCHE_CLIENT_ID,
        grant_type: 'refresh_token',
        refresh_token: refreshToken,
      },
    })
    if (response.status === 400 || response.status === 401 || response.status === 403) return null
    if (!response.ok) throw networkError(`Porsche token refresh returned HTTP ${response.status}`)
    return readJson(response)
  }
}

function redirectTarget(response: Response): URL | null {
  if (response.status < 300 || response.status >= 400) return null
  const location = response.headers.get('location')
  if (!location) return null
  try {
    return new URL(location, `https://${PORSCHE_AUTH_HOST}`)
  } catch {
    return null
  }
}

async function readJson(response: Response): Promise<TokenResponse> {
  try {
    return (await response.json()) as TokenResponse
  } catch (err) {
    throw networkError('Porsche login returned invalid JSON', err)
  }
}

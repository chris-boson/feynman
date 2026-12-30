// @vitest-environment node
import { createHash } from 'node:crypto'
import { describe, it, expect, vi, afterEach } from 'vitest'
import { PorscheSession, buildPkcePair, type PorscheSessionOptions } from '@/lib/integrations/adapters/porsche/auth'
import { ErrorCode } from '@/lib/integrations/types'
import {
  ACCESS_TOKEN,
  AUTH_CODE,
  CAPTCHA_IMAGE,
  LOGIN_STATE,
  REFRESHED_ACCESS_TOKEN,
  REFRESH_TOKEN,
  TEST_EMAIL,
  TEST_PASSWORD,
  fakePorsche,
  noSleep,
  type FakePorscheOptions,
} from './fixtures'

const ID = 'identity.porsche.com'

function setup(
  opts: FakePorscheOptions = {},
  now = () => 1_800_000_000_000,
  owner: Pick<PorscheSessionOptions, 'solveCaptcha' | 'confirmSkipPasskey'> = {}
) {
  const fake = fakePorsche(opts)
  const sleep = vi.fn(noSleep)
  const session = new PorscheSession({
    email: TEST_EMAIL,
    password: TEST_PASSWORD,
    fetch: fake.fetchMock as unknown as typeof fetch,
    sleep,
    now,
    ...owner,
  })
  return { ...fake, session, sleep }
}

describe('buildPkcePair', () => {
  it('derives an S256 challenge from a URL-safe verifier', () => {
    const { verifier, challenge } = buildPkcePair()
    expect(verifier).toMatch(/^[A-Za-z0-9_-]{43,128}$/)
    expect(challenge).toBe(createHash('sha256').update(verifier).digest('base64url'))
  })
})

describe('PorscheSession login', () => {
  afterEach(() => vi.restoreAllMocks())

  it('runs the identifier-first flow and exchanges the code for a token', async () => {
    const { session, requests, sleep } = setup()
    await expect(session.getAccessToken()).resolves.toBe(ACCESS_TOKEN)

    expect(requests.map((r) => `${r.method} ${r.url.pathname}`)).toEqual([
      'GET /authorize',
      'POST /u/login/identifier',
      'POST /u/login/password',
      'GET /authorize/resume',
      'POST /oauth/token',
    ])

    const authorize = requests[0].url.searchParams
    expect(authorize.get('client_id')).toBeTruthy()
    expect(authorize.get('response_type')).toBe('code')
    expect(authorize.get('redirect_uri')).toBe('https://security.porsche.com/auth/en-GB/app/callback')
    expect(authorize.get('code_challenge_method')).toBe('S256')
    expect(authorize.get('scope')).toContain('offline_access')

    const identifier = requests[1]
    expect(identifier.url.searchParams.get('state')).toBe(LOGIN_STATE)
    expect(identifier.body?.get('username')).toBe(TEST_EMAIL)
    expect(identifier.body?.get('password')).toBeNull()
    expect(identifier.headers.get('cookie')).toContain('auth0=session-cookie')
    expect(identifier.headers.get('cookie')).toContain('did=device-cookie')

    expect(requests[2].body?.get('password')).toBe(TEST_PASSWORD)
    expect(requests[3].headers.get('cookie')).toContain('auth0=session-cookie-2')
    expect(sleep).toHaveBeenCalledWith(2500)

    const token = requests[4].body!
    expect(token.get('grant_type')).toBe('authorization_code')
    expect(token.get('code')).toBe(AUTH_CODE)
    const challenge = createHash('sha256').update(token.get('code_verifier')!).digest('base64url')
    expect(challenge).toBe(authorize.get('code_challenge'))
  })

  it('sends the app identity headers and refuses zstd on every request', async () => {
    const { session, requests } = setup()
    await session.getAccessToken()
    for (const r of requests) {
      expect(r.headers.get('user-agent')).toMatch(/de\.porsche\.one/)
      expect(r.headers.get('x-client-id')).toBeTruthy()
      expect(r.headers.get('accept-encoding')).toBe('gzip, deflate')
    }
  })

  it('never follows the redirect to the app callback host and never follows redirects automatically', async () => {
    const { session, requests, fetchMock } = setup()
    await session.getAccessToken()
    expect(requests.every((r) => r.url.host === ID)).toBe(true)
    for (const [, init] of fetchMock.mock.calls) expect(init?.redirect).toBe('manual')
  })

  it('sends a fresh random state with each authorize request', async () => {
    const a = setup()
    const b = setup()
    await a.session.getAccessToken()
    await b.session.getAccessToken()
    const stateA = a.requests[0].url.searchParams.get('state')!
    const stateB = b.requests[0].url.searchParams.get('state')!
    expect(stateA).toMatch(/^[A-Za-z0-9_-]{16,}$/)
    expect(stateA).not.toBe(stateB)
  })

  it('uses the code straight away when Auth0 still has a session', async () => {
    const { session, requests } = setup({ existingSession: true })
    await expect(session.getAccessToken()).resolves.toBe(ACCESS_TOKEN)
    expect(requests.map((r) => r.url.pathname)).toEqual(['/authorize', '/oauth/token'])
  })

  it('reuses a valid token without further requests', async () => {
    const { session, requests } = setup()
    await session.getAccessToken()
    const before = requests.length
    await expect(session.getAccessToken()).resolves.toBe(ACCESS_TOKEN)
    expect(requests.length).toBe(before)
  })

  it('logs in only once for concurrent callers', async () => {
    const { session, count } = setup()
    const tokens = await Promise.all([session.getAccessToken(), session.getAccessToken()])
    expect(tokens).toEqual([ACCESS_TOKEN, ACCESS_TOKEN])
    expect(count('GET', ID, '/authorize')).toBe(1)
  })

  it('reports token lifetime and refresh-token presence without the values', async () => {
    const { session } = setup()
    expect(session.tokenInfo()).toBeNull()
    await session.getAccessToken()
    expect(session.tokenInfo()).toEqual({
      expiresInSeconds: 3600,
      hasRefreshToken: true,
    })
  })
})

describe('PorscheSession stops on login obstacles', () => {
  it.each([
    ['captcha on the identifier step', { identifierStatus: 400 }, 'captcha_required', false],
    ['wrong e-mail', { identifierStatus: 401 }, 'wrong_credentials', false],
    ['wrong password', { passwordStatus: 400 }, 'wrong_credentials', true],
    ['a locked account', { passwordStatus: 423 }, 'account_locked', true],
    ['a changed login flow', { authorizeStatus: 403 }, 'login_flow_changed', false],
    ['the passkey enrolment screen', { passkeyEnrollment: true }, 'passkey_enrollment', true],
  ] as const)('%s', async (_label, opts, reason, passwordSent) => {
    const { session, requests, count } = setup(opts)
    const err = await session.getAccessToken().catch((e) => e)
    expect(err).toMatchObject({
      code: ErrorCode.UNAUTHORIZED,
      recoverable: false,
      details: { reason },
    })
    expect(count('POST', ID, '/u/login/password')).toBe(passwordSent ? 1 : 0)
    expect(count('POST', ID, '/u/passkey-enrollment')).toBe(0)
    expect(count('POST', ID, '/oauth/token')).toBe(0)

    // Latched: retrying must not hit the login again (repeated password posts invite a lockout).
    const before = requests.length
    await expect(session.getAccessToken()).rejects.toBe(err)
    expect(requests.length).toBe(before)
    expect(session.blockedReason).toBe(reason)
  })

  it('never puts the password, e-mail or tokens into errors or logs', async () => {
    const logged: string[] = []
    for (const level of ['log', 'info', 'warn', 'error', 'debug'] as const) {
      vi.spyOn(console, level).mockImplementation((...args: unknown[]) => {
        logged.push(args.map(String).join(' '))
      })
    }
    const messages: string[] = []
    for (const opts of [{ identifierStatus: 400 }, { passwordStatus: 400 }, { passkeyEnrollment: true }]) {
      const err = await setup(opts)
        .session.getAccessToken()
        .catch((e) => e)
      messages.push(err.message, JSON.stringify(err.toJSON()))
    }
    const ok = setup()
    await ok.session.getAccessToken()
    messages.push(JSON.stringify(ok.session.tokenInfo()))

    for (const text of [...messages, ...logged]) {
      for (const secret of [TEST_PASSWORD, TEST_EMAIL, ACCESS_TOKEN, REFRESH_TOKEN, AUTH_CODE]) {
        expect(text).not.toContain(secret)
      }
    }
    vi.restoreAllMocks()
  })
})

describe('PorscheSession with the owner at the keyboard', () => {
  it('shows the captcha to the owner and continues with their answer', async () => {
    const solveCaptcha = vi.fn(async () => ' abc12 ')
    const { session, count } = setup({ captchaAnswer: 'abc12' }, undefined, {
      solveCaptcha,
    })
    await expect(session.getAccessToken()).resolves.toBe(ACCESS_TOKEN)
    expect(solveCaptcha.mock.calls).toEqual([[CAPTCHA_IMAGE]])
    expect(count('POST', ID, '/u/login/identifier')).toBe(2)
  })

  it('stops after one wrong captcha answer without sending the password', async () => {
    const solveCaptcha = vi.fn(async () => 'wrong')
    const { session, count } = setup({ captchaAnswer: 'abc12' }, undefined, {
      solveCaptcha,
    })
    await expect(session.getAccessToken()).rejects.toMatchObject({
      details: { reason: 'captcha_required' },
    })
    expect(solveCaptcha).toHaveBeenCalledTimes(1)
    expect(count('POST', ID, '/u/login/password')).toBe(0)
  })

  it('skips the passkey screen only when the owner agrees', async () => {
    const yes = setup({ passkeyEnrollment: true }, undefined, {
      confirmSkipPasskey: async () => true,
    })
    await expect(yes.session.getAccessToken()).resolves.toBe(ACCESS_TOKEN)
    const skip = yes.requests.find((r) => r.method === 'POST' && r.url.pathname === '/u/passkey-enrollment')
    expect(Object.fromEntries(skip!.body!)).toMatchObject({
      kept: '1',
      state: 'passkey-state',
      action: 'abort-passkey-enrollment',
    })

    const no = setup({ passkeyEnrollment: true }, undefined, {
      confirmSkipPasskey: async () => false,
    })
    await expect(no.session.getAccessToken()).rejects.toMatchObject({
      details: { reason: 'passkey_enrollment' },
    })
    expect(no.count('POST', ID, '/u/passkey-enrollment')).toBe(0)
  })
})

describe('PorscheSession refresh', () => {
  it('refreshes an expiring token with the refresh token', async () => {
    let t = 1_800_000_000_000
    const { session, requests, count } = setup({}, () => t)
    await session.getAccessToken()
    t += 3600_000 - 30_000
    await expect(session.getAccessToken()).resolves.toBe(REFRESHED_ACCESS_TOKEN)
    const refresh = requests.at(-1)!
    expect(refresh.body?.get('grant_type')).toBe('refresh_token')
    expect(refresh.body?.get('refresh_token')).toBe(REFRESH_TOKEN)
    expect(count('GET', ID, '/authorize')).toBe(1)
  })

  it('keeps the old refresh token when the response omits one', async () => {
    let t = 1_800_000_000_000
    const { session, requests } = setup({ refreshOmitsRefreshToken: true }, () => t)
    await session.getAccessToken()
    t += 3600_000
    await session.getAccessToken()
    t += 3600_000
    await session.getAccessToken()
    const refreshes = requests.filter((r) => r.body?.get('grant_type') === 'refresh_token')
    expect(refreshes.map((r) => r.body?.get('refresh_token'))).toEqual([REFRESH_TOKEN, REFRESH_TOKEN])
  })

  it('falls back to a full login when the refresh token is rejected', async () => {
    let t = 1_800_000_000_000
    const { session, count } = setup({ refreshStatus: 403 }, () => t)
    await session.getAccessToken()
    t += 3600_000
    await expect(session.getAccessToken()).resolves.toBe(ACCESS_TOKEN)
    expect(count('GET', ID, '/authorize')).toBe(2)
  })

  it('refreshes after invalidate() even if the token looks valid', async () => {
    const { session, requests } = setup()
    await session.getAccessToken()
    session.invalidate()
    await expect(session.getAccessToken()).resolves.toBe(REFRESHED_ACCESS_TOKEN)
    expect(requests.at(-1)!.body?.get('grant_type')).toBe('refresh_token')
  })
})

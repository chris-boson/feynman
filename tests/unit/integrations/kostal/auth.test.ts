import { describe, it, expect, vi, beforeEach } from 'vitest'
import { createKostalSession } from '@/lib/integrations/adapters/kostal/auth'
import { IntegrationError } from '@/lib/integrations/types'
import { ErrorCode } from '@/lib/integrations/types'

describe('createKostalSession (SCRAM-SHA-256 + AES-256-GCM)', () => {
  beforeEach(() => {
    vi.restoreAllMocks()
  })

  it('completes a 6-step handshake and returns a sessionId', async () => {
    const fetchMock = vi.fn()

    // Step 1: auth/start response
    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        nonce: 'serverNonce',
        transactionId: 'txId123',
        salt: Buffer.from('somesalt').toString('base64'),
        rounds: 1000,
      }),
    })
    // Step 2: auth/finish response
    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        token: Buffer.from('mocktoken').toString('base64'),
        signature: Buffer.from('mocksig').toString('base64'),
      }),
    })
    // Step 3: auth/create_session response
    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        sessionId: 'session-uuid-1234',
      }),
    })

    vi.stubGlobal('fetch', fetchMock)

    const sessionId = await createKostalSession('192.168.1.1', '')

    expect(sessionId).toBe('session-uuid-1234')
    expect(fetchMock).toHaveBeenCalledTimes(3)
  })

  it('uses empty string password path without errors', async () => {
    const fetchMock = vi.fn()

    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        nonce: 'serverNonce',
        transactionId: 'txId456',
        salt: Buffer.from('testsalt').toString('base64'),
        rounds: 1000,
      }),
    })
    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        token: Buffer.from('token').toString('base64'),
        signature: Buffer.from('sig').toString('base64'),
      }),
    })
    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({ sessionId: 'session-empty-pw' }),
    })

    vi.stubGlobal('fetch', fetchMock)

    const sessionId = await createKostalSession('192.168.1.1', '')
    expect(sessionId).toBe('session-empty-pw')
  })

  it('sends clientProof in auth/finish request', async () => {
    const fetchMock = vi.fn()

    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        nonce: 'srvNonce',
        transactionId: 'tx789',
        salt: Buffer.from('salt123').toString('base64'),
        rounds: 1000,
      }),
    })
    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        token: Buffer.from('tok').toString('base64'),
        signature: Buffer.from('sig').toString('base64'),
      }),
    })
    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({ sessionId: 'sid' }),
    })

    vi.stubGlobal('fetch', fetchMock)

    await createKostalSession('192.168.1.1', 'testpass')

    const finishCall = fetchMock.mock.calls[1]
    const finishBody = JSON.parse(finishCall[1].body)
    expect(finishBody).toHaveProperty('proof')
    expect(typeof finishBody.proof).toBe('string')
    expect(finishBody.proof.length).toBeGreaterThan(0)
  })

  it('throws IntegrationError UNAUTHORIZED on 401 from auth/start', async () => {
    const fetchMock = vi.fn().mockResolvedValue({
      ok: false,
      status: 401,
      json: async () => ({ message: 'Unauthorized' }),
    })
    vi.stubGlobal('fetch', fetchMock)

    await expect(createKostalSession('192.168.1.1', 'wrongpw')).rejects.toMatchObject({
      code: ErrorCode.UNAUTHORIZED,
    })
  })

  it('throws IntegrationError CONNECTION_FAILED on network error', async () => {
    vi.stubGlobal('fetch', vi.fn().mockRejectedValue(new Error('ECONNREFUSED')))

    await expect(createKostalSession('192.168.1.1', '')).rejects.toMatchObject({
      code: ErrorCode.CONNECTION_FAILED,
    })
  })

  it('sends iv, tag, transactionId, and payload in create_session request', async () => {
    const fetchMock = vi.fn()

    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        nonce: 'n1',
        transactionId: 'tx1',
        salt: Buffer.from('s').toString('base64'),
        rounds: 1000,
      }),
    })
    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        token: Buffer.from('t').toString('base64'),
        signature: Buffer.from('s').toString('base64'),
      }),
    })
    fetchMock.mockResolvedValueOnce({
      ok: true,
      json: async () => ({ sessionId: 'final-sid' }),
    })

    vi.stubGlobal('fetch', fetchMock)

    await createKostalSession('192.168.1.1', '')

    const createSessionCall = fetchMock.mock.calls[2]
    const body = JSON.parse(createSessionCall[1].body)
    expect(body).toHaveProperty('iv')
    expect(body).toHaveProperty('tag')
    expect(body).toHaveProperty('transactionId')
    expect(body).toHaveProperty('payload')
  })
})

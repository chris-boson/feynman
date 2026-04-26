import { describe, it, expect, vi, beforeEach } from 'vitest'
import { fetchProcessData } from '@/lib/integrations/adapters/kostal/client'
import { ErrorCode } from '@/lib/integrations/types'

describe('fetchProcessData', () => {
  beforeEach(() => {
    vi.restoreAllMocks()
  })

  it('sends POST to /api/v1/processdata with Authorization: Session header', async () => {
    const fetchMock = vi.fn().mockResolvedValue({
      ok: true,
      json: async () => [
        {
          moduleid: 'devices:local',
          processdata: [{ id: 'Dc_P', value: 4000 }],
        },
      ],
    })
    vi.stubGlobal('fetch', fetchMock)

    await fetchProcessData('192.168.1.1', 'my-session-id', [
      { moduleid: 'devices:local', processdataids: ['Dc_P'] },
    ])

    expect(fetchMock).toHaveBeenCalledWith(
      'http://192.168.1.1/api/v1/processdata',
      expect.objectContaining({
        method: 'POST',
        headers: expect.objectContaining({
          'Authorization': 'Session my-session-id',
          'Content-Type': 'application/json',
        }),
      })
    )
  })

  it('does not include sessionId in URL path or query params', async () => {
    const fetchMock = vi.fn().mockResolvedValue({
      ok: true,
      json: async () => [],
    })
    vi.stubGlobal('fetch', fetchMock)

    await fetchProcessData('192.168.1.1', 'secret-session', [])

    const calledUrl: string = fetchMock.mock.calls[0][0]
    expect(calledUrl).not.toContain('secret-session')
    expect(calledUrl).not.toContain('?')
  })

  it('returns parsed process data response on success', async () => {
    const responseData = [
      {
        moduleid: 'devices:local',
        processdata: [
          { id: 'Dc_P', value: 4000 },
          { id: 'Home_P', value: 3500 },
        ],
      },
    ]
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({
      ok: true,
      json: async () => responseData,
    }))

    const result = await fetchProcessData('192.168.1.1', 'sid', [
      { moduleid: 'devices:local', processdataids: ['Dc_P', 'Home_P'] },
    ])

    expect(result).toEqual(responseData)
  })

  it('throws IntegrationError UNAUTHORIZED on 401 response', async () => {
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({
      ok: false,
      status: 401,
    }))

    await expect(
      fetchProcessData('192.168.1.1', 'sid', [])
    ).rejects.toMatchObject({ code: ErrorCode.UNAUTHORIZED })
  })

  it('handles partial module absence without throw', async () => {
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({
      ok: true,
      json: async () => [
        {
          moduleid: 'devices:local',
          processdata: [{ id: 'Home_P', value: 2000 }],
          // Dc_P and Grid_P absent — not an error
        },
      ],
    }))

    const result = await fetchProcessData('192.168.1.1', 'sid', [
      { moduleid: 'devices:local', processdataids: ['Dc_P', 'Home_P', 'Grid_P'] },
    ])

    expect(result).toHaveLength(1)
    expect(result[0].processdata).toHaveLength(1)
  })
})

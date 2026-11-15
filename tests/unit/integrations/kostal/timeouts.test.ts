import { afterEach, describe, expect, it, vi } from 'vitest'
import { fetchProcessData } from '@/lib/integrations/adapters/kostal/client'
import { fetchLogData } from '@/lib/integrations/adapters/kostal/logdata'
import { createKostalSession } from '@/lib/integrations/adapters/kostal/auth'

// A request left hanging across laptop sleep would otherwise never settle.
describe('Kostal requests carry an abort signal', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('processdata', async () => {
    const fetchMock = vi.fn().mockResolvedValue({ ok: true, status: 200, json: async () => [] })
    vi.stubGlobal('fetch', fetchMock)
    await fetchProcessData('192.168.1.1', 's', [])
    expect(fetchMock.mock.calls[0][1].signal).toBeInstanceOf(AbortSignal)
  })

  it('logdata', async () => {
    const fetchMock = vi.fn().mockResolvedValue({ ok: true, status: 200, text: async () => '' })
    vi.stubGlobal('fetch', fetchMock)
    await fetchLogData('192.168.1.1', 's', '2026-11-01', '2026-11-02')
    expect(fetchMock.mock.calls[0][1].signal).toBeInstanceOf(AbortSignal)
  })

  it('login', async () => {
    const fetchMock = vi.fn().mockRejectedValue(new Error('down'))
    vi.stubGlobal('fetch', fetchMock)
    await expect(createKostalSession('192.168.1.1', '')).rejects.toThrow()
    expect(fetchMock.mock.calls[0][1].signal).toBeInstanceOf(AbortSignal)
  })
})

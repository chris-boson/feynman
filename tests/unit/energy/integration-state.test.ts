import { describe, it, expect } from 'vitest'
import { pickInstance, isStale } from '@/lib/energy/integration-state'

const inst = (id: string, adapterId: string, status: string) => ({ id, adapterId, status })

describe('pickInstance', () => {
  it('prefers a connected instance of the adapter', () => {
    const list = [inst('a', 'kostal', 'error'), inst('b', 'kostal', 'connected'), inst('c', 'mypv', 'connected')]
    expect(pickInstance(list, 'kostal')?.id).toBe('b')
  })

  it('falls back to any instance of the adapter', () => {
    expect(pickInstance([inst('a', 'kostal', 'disconnected')], 'kostal')?.id).toBe('a')
  })

  it('returns null when the adapter has no instance', () => {
    expect(pickInstance([inst('c', 'mypv', 'connected')], 'kostal')).toBeNull()
  })
})

describe('isStale', () => {
  const now = new Date('2026-11-15T10:00:30Z').getTime()

  it('is stale when the last update is older than the threshold', () => {
    expect(isStale('2026-11-15T10:00:00Z', now, 20000)).toBe(true)
  })

  it('is fresh within the threshold', () => {
    expect(isStale('2026-11-15T10:00:20Z', now, 20000)).toBe(false)
  })

  it('treats a missing timestamp as stale', () => {
    expect(isStale(undefined, now, 20000)).toBe(true)
  })
})

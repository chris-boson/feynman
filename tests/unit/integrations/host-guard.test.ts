import { describe, it, expect } from 'vitest'
import { isSSRFSafeHost, lanHostSchema } from '@/lib/integrations/adapters/host-guard'

describe('isSSRFSafeHost', () => {
  it.each(['127.0.0.1', '127.1.2.3', '169.254.169.254'])('rejects %s', (host) => {
    expect(isSSRFSafeHost(host)).toBe(false)
  })

  it.each(['heating-rod.local', '10.0.0.5', '192.168.1.20'])('accepts %s', (host) => {
    expect(isSSRFSafeHost(host)).toBe(true)
  })
})

describe('lanHostSchema', () => {
  const schema = lanHostSchema('Device host')

  it('requires a non-empty host', () => {
    expect(schema.safeParse('').success).toBe(false)
  })

  it('rejects loopback and link-local addresses', () => {
    expect(schema.safeParse('127.0.0.1').success).toBe(false)
    expect(schema.safeParse('169.254.169.254').success).toBe(false)
  })

  it('carries the description for the config form', () => {
    expect(schema.description).toBe('Device host')
  })
})

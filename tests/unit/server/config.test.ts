import { describe, expect, it } from 'vitest'
import { mkdtempSync, writeFileSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { loadConfig, parseConfig } from '@/lib/config'
import { ADAPTERS } from '@/lib/integrations/adapters'

describe('parseConfig', () => {
  it('validates each device block with its adapter schema and fills defaults', () => {
    const cfg = parseConfig(
      { devices: { kostal: { host: '192.168.1.10', password: '' }, mypv: { host: '192.168.1.11' } } },
      ADAPTERS
    )
    expect(cfg.devices.map((d) => d.id)).toEqual(['kostal', 'mypv'])
    expect(cfg.devices[0].config).toMatchObject({ host: '192.168.1.10', password: '' })
    expect(cfg.settings).toEqual({ car: { minChargeW: 4100, detectAboveW: 3800 }, house: { baseLoadW: 250 } })
  })

  it('keeps owner settings from the file', () => {
    const cfg = parseConfig({ devices: {}, car: { minChargeW: 4500, detectAboveW: 2500 } }, ADAPTERS)
    expect(cfg.settings.car.minChargeW).toBe(4500)
    expect(cfg.settings.car.detectAboveW).toBe(2500)
  })

  it('rejects an unknown device id and names the known ones', () => {
    expect(() => parseConfig({ devices: { tesla: {} } }, ADAPTERS)).toThrow(/tesla.*kostal/)
  })

  it('rejects a device block that fails its adapter schema', () => {
    expect(() => parseConfig({ devices: { mypv: { host: '127.0.0.1' } } }, ADAPTERS)).toThrow(/mypv/)
  })

  it('rejects a detection threshold above the minimum charge power, which would never see the car', () => {
    expect(() => parseConfig({ devices: {}, car: { minChargeW: 4000, detectAboveW: 5000 } }, ADAPTERS)).toThrow(
      /detectAboveW/
    )
  })
})

describe('loadConfig', () => {
  const dir = mkdtempSync(join(tmpdir(), 'feynman-config-'))

  it('reads the file at the given path', () => {
    const path = join(dir, 'ok.json')
    writeFileSync(path, JSON.stringify({ devices: { mypv: { host: '192.168.1.11' } } }))
    expect(loadConfig(path).devices).toHaveLength(1)
  })

  it('explains a missing file', () => {
    expect(() => loadConfig(join(dir, 'missing.json'))).toThrow(/feynman\.config\.example\.json/)
  })

  it('explains invalid JSON', () => {
    const path = join(dir, 'bad.json')
    writeFileSync(path, '{ nope')
    expect(() => loadConfig(path)).toThrow(/JSON/)
  })

  it('the committed example is valid', () => {
    expect(() => loadConfig(join(process.cwd(), 'feynman.config.example.json'))).not.toThrow()
  })
})

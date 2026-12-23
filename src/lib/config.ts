import { readFileSync } from 'fs'
import { join } from 'path'
import { z } from 'zod'
import { ADAPTERS, type AdapterFactories } from './integrations/adapters'
import { ownerSettingsSchema, type OwnerSettings } from './settings'

export interface DeviceConfig {
  id: string
  config: unknown
}

export interface FeynmanConfig {
  devices: DeviceConfig[]
  settings: OwnerSettings
}

export function configPath(): string {
  return process.env.FEYNMAN_CONFIG || join(process.cwd(), 'feynman.config.json')
}

export function parseConfig(raw: unknown, adapters: AdapterFactories): FeynmanConfig {
  const top = z.object({ devices: z.record(z.unknown()).default({}) }).passthrough().parse(raw)
  const devices = Object.entries(top.devices).map(([id, block]) => {
    const factory = adapters[id]
    if (!factory) {
      throw new Error(`Unknown device "${id}" in config; known: ${Object.keys(adapters).join(', ')}`)
    }
    const result = factory().configSchema.safeParse(block)
    if (!result.success) {
      const issues = result.error.issues.map((i) => `${i.path.join('.') || '(block)'}: ${i.message}`).join('; ')
      throw new Error(`Invalid config for device "${id}": ${issues}`)
    }
    return { id, config: result.data }
  })
  const settings = ownerSettingsSchema.safeParse(raw)
  if (!settings.success) {
    throw new Error(
      `Invalid settings: ${settings.error.issues.map((i) => `${i.path.join('.')}: ${i.message}`).join('; ')}`
    )
  }
  return { devices, settings: settings.data }
}

export function loadConfig(path: string = configPath(), adapters: AdapterFactories = ADAPTERS): FeynmanConfig {
  let text: string
  try {
    // Turbopack warns (TP1004) on every request for an fs path with no constant part.
    text = readFileSync(`${path.replace(/\.json$/, '')}.json`, 'utf8')
  } catch {
    throw new Error(`No config at ${path}. Copy feynman.config.example.json to feynman.config.json and set the hosts.`)
  }
  let raw: unknown
  try {
    raw = JSON.parse(text)
  } catch (err) {
    throw new Error(`Config at ${path} is not valid JSON: ${(err as Error).message}`)
  }
  return parseConfig(raw, adapters)
}

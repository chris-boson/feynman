import { ErrorCode, IntegrationError } from '../../types'
import { PorscheApi, type TokenSource } from './client'
import type { PorscheOverview } from './types'

// The car itself never accepts less.
export const MIN_TARGET_PERCENT = 25

const COMMAND_POLL_MS = 2_000
const COMMAND_TIMEOUT_MS = 240_000

export interface TargetCommand {
  key: 'CHARGING_SETTINGS_EDIT' | 'CHARGING_PROFILES_EDIT'
  payload: Record<string, unknown>
}

export interface TargetChangePlan {
  previousPercent: number
  change: TargetCommand
  restore: TargetCommand
}

export type CommandOutcome = 'PERFORMED' | 'ERROR' | 'TIMEOUT'

type Json = Record<string, unknown>

const isRecord = (value: unknown): value is Json => value !== null && typeof value === 'object' && !Array.isArray(value)

function invalid(message: string): IntegrationError {
  return new IntegrationError(ErrorCode.INVALID_CONFIG, message, {
    recoverable: true,
  })
}

function measurement(overview: PorscheOverview, key: string): Json | null {
  const entry = overview.measurements?.find((m) => m?.key === key && m.status?.isEnabled !== false)
  return isRecord(entry?.value) ? entry.value : null
}

function settingsCommand(targetSoc: number): TargetCommand {
  return { key: 'CHARGING_SETTINGS_EDIT', payload: { targetSoc, spin: null } }
}

function pickProfile(profiles: Json[], activeMinSoc: unknown, wantedId: string | undefined): Json {
  if (wantedId !== undefined) {
    const wanted = profiles.find((p) => String(p.id) === wantedId)
    if (!wanted) throw invalid(`There is no charging profile with id ${wantedId}`)
    return wanted
  }
  const enabled = profiles.filter((p) => p.isEnabled === true)
  const matching = enabled.filter((p) => p.minSoc === activeMinSoc)
  const candidates = matching.length > 0 ? matching : enabled
  if (candidates.length === 1) return candidates[0]
  const list = profiles.map((p) => `id ${String(p.id)} (${String(p.minSoc)} %)`).join(', ')
  throw invalid(`Cannot tell which charging profile is active: ${list}`)
}

/**
 * Cars with departures keep one target in the charging settings; older ones keep it per charging profile, and the
 * API only accepts the whole profile list back. Follows set_target_soc in pyporscheconnectapi 0.2.11.
 */
export function planTargetChange(
  overview: PorscheOverview,
  targetPercent: number,
  profileId?: string
): TargetChangePlan {
  if (!Number.isInteger(targetPercent) || targetPercent < MIN_TARGET_PERCENT || targetPercent > 100) {
    throw invalid(`The target must be a whole number from ${MIN_TARGET_PERCENT} to 100`)
  }
  const summary = measurement(overview, 'CHARGING_SUMMARY')

  if (measurement(overview, 'DEPARTURES')) {
    const previous = measurement(overview, 'CHARGING_SETTINGS')?.targetSoc ?? summary?.targetSoC
    if (typeof previous !== 'number')
      throw invalid('The car does not report its current target, so it could not be restored')
    return {
      previousPercent: previous,
      change: settingsCommand(targetPercent),
      restore: settingsCommand(previous),
    }
  }

  const list = measurement(overview, 'CHARGING_PROFILES')?.list
  const profiles = Array.isArray(list) ? list.filter(isRecord) : []
  if (profiles.length === 0) throw invalid('The car reports neither departures nor charging profiles')
  const activeMinSoc = isRecord(summary?.chargingProfile) ? summary.chargingProfile.minSoC : undefined
  const active = pickProfile(profiles, activeMinSoc, profileId)
  if (typeof active.minSoc !== 'number') {
    throw invalid('The charging profile does not report its target, so it could not be restored')
  }
  const command = (items: Json[]): TargetCommand => ({
    key: 'CHARGING_PROFILES_EDIT',
    payload: { list: structuredClone(items) },
  })
  return {
    previousPercent: active.minSoc,
    change: command(profiles.map((p) => (p === active ? { ...p, minSoc: targetPercent } : p))),
    restore: command(profiles),
  }
}

export interface TargetControlOptions {
  fetch?: typeof fetch
  sleep?: (ms: number) => Promise<void>
}

/** The only code that sends anything to the car, and the only thing it can send is a charging target. */
export class PorscheTargetControl {
  private readonly api: PorscheApi
  private readonly sleep: (ms: number) => Promise<void>

  constructor(tokens: TokenSource, options: TargetControlOptions = {}) {
    this.api = new PorscheApi(tokens, options.fetch)
    this.sleep = options.sleep ?? ((ms) => new Promise((resolve) => setTimeout(resolve, ms)))
  }

  async send(vin: string, command: TargetCommand, isAborted: () => boolean = () => false): Promise<CommandOutcome> {
    const path = `/connect/v1/vehicles/${encodeURIComponent(vin)}/commands`
    let status = commandStatus(await this.api.request('POST', path, command))
    for (let waited = 0; ; waited += COMMAND_POLL_MS) {
      if (status.result === 'PERFORMED' || status.result === 'ERROR') return status.result
      if (!status.id || waited >= COMMAND_TIMEOUT_MS || isAborted()) return 'TIMEOUT'
      await this.sleep(COMMAND_POLL_MS)
      const next = commandStatus(await this.api.request('GET', `${path}/${encodeURIComponent(status.id)}`))
      status = { id: status.id, result: next.result }
    }
  }
}

function commandStatus(body: unknown): {
  id: string | null
  result: string | null
} {
  const status = isRecord(body) && isRecord(body.status) ? body.status : {}
  return {
    id: typeof status.id === 'string' ? status.id : null,
    result: typeof status.result === 'string' ? status.result : null,
  }
}

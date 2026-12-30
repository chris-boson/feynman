import { ErrorCode, IntegrationError } from '../../types'
import { mapPorscheOverview } from './adapter'
import { planTargetChange, type CommandOutcome, type TargetChangePlan, type TargetCommand } from './target-control'
import type { PorscheOverview, PorscheState } from './types'

// Porsche answers 429 to sustained fast polling; ten reads per phase stays well inside what on-demand use tolerates.
const OBSERVE_INTERVAL_MS = 30_000
const OBSERVE_READS = 10
const RESTORE_RETRY_MS = 15_000
const LEVEL_READ_INTERVAL_MS = 10_000
const LEVEL_READS = 12
// Long enough for the owner to look at the Porsche app before the old target returns.
const LEVEL_HOLD_MS = 60_000

export interface TargetTestDeps {
  read: () => Promise<PorscheOverview>
  send: (command: TargetCommand, isAborted?: () => boolean) => Promise<CommandOutcome>
  sleep: (ms: number) => Promise<void>
  now: () => number
  log: (line: string) => void
  isAborted: () => boolean
}

export interface TargetTestResult {
  previousPercent: number
  changeOutcome: CommandOutcome | 'REJECTED' | 'UNKNOWN'
  restoreOutcome: CommandOutcome | 'NOT_NEEDED' | 'FAILED'
  stoppedAfterSeconds: number | null
  resumedAfterSeconds: number | null
  finalTargetPercent: number | null
}

function refuse(message: string): never {
  throw new IntegrationError(ErrorCode.INVALID_CONFIG, message, {
    recoverable: true,
  })
}

const describeError = (err: unknown): string => (err instanceof IntegrationError ? err.message : 'unexpected error')

const wasRejected = (err: unknown): boolean => {
  const status = err instanceof IntegrationError ? err.details?.status : undefined
  return typeof status === 'number' && status >= 400 && status < 500 && status !== 408
}

export function describeState(state: PorscheState): string {
  return [
    `battery ${state.socPercent ?? '?'} %`,
    `target ${state.targetSocPercent ?? '?'} %`,
    `status ${state.chargingStatus ?? '?'}`,
    `power ${state.chargingPowerKw ?? '?'} kW`,
    `reported by the car ${state.vehicleReportedAt ?? '?'}`,
  ].join(', ')
}

async function applyChange(
  { send, log, isAborted }: TargetTestDeps,
  plan: TargetChangePlan,
  targetPercent: number
): Promise<TargetTestResult['changeOutcome']> {
  log(`Setting the target from ${plan.previousPercent} % to ${targetPercent} % (${plan.change.key})`)
  try {
    const outcome = await send(plan.change, isAborted)
    log(`Change command: ${outcome}`)
    return outcome
  } catch (err) {
    log(`Change command failed (${describeError(err)})`)
    return wasRejected(err) ? 'REJECTED' : 'UNKNOWN'
  }
}

async function restoreTarget(
  { send, sleep, log }: TargetTestDeps,
  plan: TargetChangePlan
): Promise<TargetTestResult['restoreOutcome']> {
  for (let attempt = 0; attempt < 2; attempt++) {
    if (attempt > 0) await sleep(RESTORE_RETRY_MS)
    try {
      const outcome = await send(plan.restore)
      log(`Restore command: ${outcome}`)
      if (outcome === 'PERFORMED') return outcome
    } catch (err) {
      log(`Restore command failed (${describeError(err)})`)
    }
  }
  return 'FAILED'
}

/** Lowers the target below the battery level while the car charges, watches, then always puts the old target back. */
export async function runTargetTest(
  deps: TargetTestDeps,
  options: { targetPercent: number; profileId?: string }
): Promise<TargetTestResult> {
  const { read, sleep, now, log, isAborted } = deps
  const overview = await read()
  const before = mapPorscheOverview(overview)
  log(`Before: ${describeState(before)}`)
  if (before.charging !== true) refuse('The car does not report that it is charging, so stopping it cannot be tested')
  if (before.socPercent === null) refuse('The car does not report its battery level')
  if (options.targetPercent >= before.socPercent) {
    refuse(`The test target must be below the battery level (${before.socPercent} %)`)
  }
  const plan = planTargetChange(overview, options.targetPercent, options.profileId)

  const watch = async (wanted: boolean, stopEarly: () => boolean): Promise<number | null> => {
    const start = now()
    for (let i = 0; i < OBSERVE_READS && !stopEarly(); i++) {
      await sleep(OBSERVE_INTERVAL_MS)
      if (stopEarly()) return null
      const seconds = Math.round((now() - start) / 1000)
      try {
        const state = mapPorscheOverview(await read())
        log(`  after ${seconds} s: ${describeState(state)}`)
        if (state.charging === wanted) return seconds
      } catch (err) {
        log(`  after ${seconds} s: could not read the car (${describeError(err)})`)
        return null
      }
    }
    return null
  }

  const changeOutcome = await applyChange(deps, plan, options.targetPercent)
  let stoppedAfterSeconds: number | null = null
  if (changeOutcome === 'PERFORMED' || changeOutcome === 'TIMEOUT') {
    stoppedAfterSeconds = await watch(false, isAborted)
  }

  let restoreOutcome: TargetTestResult['restoreOutcome'] = 'NOT_NEEDED'
  let resumedAfterSeconds: number | null = null
  if (changeOutcome !== 'REJECTED') {
    log(`Putting the target back to ${plan.previousPercent} %`)
    restoreOutcome = await restoreTarget(deps, plan)
    if (restoreOutcome === 'PERFORMED' && stoppedAfterSeconds !== null) {
      resumedAfterSeconds = await watch(true, isAborted)
    }
  }

  let finalTargetPercent: number | null = null
  try {
    finalTargetPercent = mapPorscheOverview(await read()).targetSocPercent
  } catch (err) {
    log(`Could not read the target afterwards (${describeError(err)})`)
  }
  return {
    previousPercent: plan.previousPercent,
    changeOutcome,
    restoreOutcome,
    stoppedAfterSeconds,
    resumedAfterSeconds,
    finalTargetPercent,
  }
}

export interface LevelTestResult {
  previousPercent: number
  changeOutcome: TargetTestResult['changeOutcome']
  restoreOutcome: TargetTestResult['restoreOutcome']
  changeSeenAfterSeconds: number | null
  restoreSeenAfterSeconds: number | null
  finalTargetPercent: number | null
}

/** Changes the target, checks that Porsche reports the new value, then always puts the old one back. */
export async function runLevelTest(
  deps: TargetTestDeps,
  options: { targetPercent: number; profileId?: string }
): Promise<LevelTestResult> {
  const { read, sleep, now, log, isAborted } = deps
  const overview = await read()
  log(`Before: ${describeState(mapPorscheOverview(overview))}`)
  const plan = planTargetChange(overview, options.targetPercent, options.profileId)
  if (plan.previousPercent === options.targetPercent) refuse(`The target already is ${options.targetPercent} %`)

  let lastTarget: number | null = null
  const waitForTarget = async (wanted: number, stopEarly: () => boolean): Promise<number | null> => {
    const start = now()
    for (let i = 0; i < LEVEL_READS && !stopEarly(); i++) {
      await sleep(LEVEL_READ_INTERVAL_MS)
      const seconds = Math.round((now() - start) / 1000)
      try {
        const state = mapPorscheOverview(await read())
        lastTarget = state.targetSocPercent
        log(`  after ${seconds} s: ${describeState(state)}`)
        if (lastTarget === wanted) return seconds
      } catch (err) {
        log(`  after ${seconds} s: could not read the car (${describeError(err)})`)
        return null
      }
    }
    return null
  }

  const changeOutcome = await applyChange(deps, plan, options.targetPercent)
  let changeSeenAfterSeconds: number | null = null
  if (changeOutcome === 'PERFORMED' || changeOutcome === 'TIMEOUT') {
    changeSeenAfterSeconds = await waitForTarget(options.targetPercent, isAborted)
    if (changeSeenAfterSeconds !== null && !isAborted()) {
      log(`Look at the Porsche app now: it should show ${options.targetPercent} %. The old target returns in 60 s.`)
      await sleep(LEVEL_HOLD_MS)
    }
  }

  let restoreOutcome: TargetTestResult['restoreOutcome'] = 'NOT_NEEDED'
  let restoreSeenAfterSeconds: number | null = null
  if (changeOutcome !== 'REJECTED') {
    log(`Putting the target back to ${plan.previousPercent} %`)
    restoreOutcome = await restoreTarget(deps, plan)
    restoreSeenAfterSeconds = await waitForTarget(plan.previousPercent, () => false)
  }
  return {
    previousPercent: plan.previousPercent,
    changeOutcome,
    restoreOutcome,
    changeSeenAfterSeconds,
    restoreSeenAfterSeconds,
    finalTargetPercent: lastTarget,
  }
}

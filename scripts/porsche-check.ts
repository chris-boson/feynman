/**
 * Interactive check of the unofficial Porsche connection. One login covers the read-only report and, only when asked,
 * a single target-level test that puts the old value back.
 *
 *   npx vite-node scripts/porsche-check.ts
 *
 * Asks for the Porsche ID in the terminal and keeps it in memory only. The output contains no VIN, name, token or
 * credentials, so it can be shared.
 */
import { spawn } from 'node:child_process'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline/promises'
import { Writable } from 'node:stream'
import { mapPorscheOverview } from '../src/lib/integrations/adapters/porsche/adapter'
import { PorscheSession } from '../src/lib/integrations/adapters/porsche/auth'
import {
  CHARGING_COMMAND_KEYS,
  OVERVIEW_MEASUREMENTS,
  PorscheClient,
} from '../src/lib/integrations/adapters/porsche/client'
import { PorscheTargetControl } from '../src/lib/integrations/adapters/porsche/target-control'
import { describeState, runLevelTest, runTargetTest } from '../src/lib/integrations/adapters/porsche/target-test'
import type { PorscheOverview, PorscheVehicleSummary } from '../src/lib/integrations/adapters/porsche/types'
import { IntegrationError } from '../src/lib/integrations/types'

const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms))

async function ask(question: string, options: { hidden?: boolean } = {}): Promise<string> {
  let muted = false
  const output = new Writable({
    write(chunk, _encoding, done) {
      if (!muted) process.stdout.write(chunk)
      done()
    },
  })
  const rl = createInterface({ input: process.stdin, output, terminal: true })
  // Without this, Ctrl-C at a prompt leaves the promise pending and the process ends without a word.
  rl.on('SIGINT', () => {
    rl.close()
    console.log('\nStopped. Nothing was changed at this prompt.')
    process.exit(130)
  })
  try {
    const answer = rl.question(question)
    muted = options.hidden === true
    const text = await answer
    if (options.hidden) process.stdout.write('\n')
    return text
  } finally {
    rl.close()
  }
}

async function solveCaptcha(image: string): Promise<string | null> {
  const dir = await mkdtemp(join(tmpdir(), 'porsche-captcha-'))
  const file = join(dir, 'captcha.html')
  try {
    // Inside <img>, an SVG cannot run scripts.
    const src = image.replace(/&/g, '&amp;').replace(/"/g, '&quot;')
    await writeFile(file, `<!doctype html><title>Porsche captcha</title><img width="600" src="${src}">`, {
      mode: 0o600,
    })
    console.log('Porsche asks for a captcha. It opens in your browser; if it does not, open this file:')
    console.log(`  ${file}`)
    if (process.platform === 'darwin') spawn('open', [file], { stdio: 'ignore' }).on('error', () => {})
    return await ask('Characters in the picture: ')
  } finally {
    await rm(dir, { recursive: true, force: true })
  }
}

async function confirmSkipPasskey(): Promise<boolean> {
  const answer = await ask('Porsche offers to set up a passkey. Skip that and continue? (y/n) ')
  return answer.trim().toLowerCase() === 'y'
}

function describeFailure(err: unknown): string {
  if (!(err instanceof IntegrationError)) return err instanceof Error ? err.name : 'unknown error'
  return `${err.message}${err.details?.reason ? ` (${String(err.details.reason)})` : ''}`
}

async function pickVehicle(vehicles: PorscheVehicleSummary[]): Promise<string | null> {
  vehicles.forEach((v, i) => console.log(`  [${i + 1}] ${String(v.modelName)} (${String(v.modelType?.year)})`))
  if (vehicles.length === 0) return null
  const index = vehicles.length === 1 ? 0 : Number(await ask('Number of the car: ')) - 1
  const vin = vehicles[index]?.vin
  return typeof vin === 'string' ? vin : null
}

const fieldNames = (value: unknown): string =>
  value && typeof value === 'object' ? Object.keys(value).sort().join(', ') : typeof value

function printReport(overview: PorscheOverview): void {
  console.log('\n--- Report ---')
  const measurements = overview.measurements ?? []
  for (const m of measurements) {
    console.log(`  ${String(m.key)}: enabled=${String(m.status?.isEnabled)} fields=[${fieldNames(m.value)}]`)
  }
  const missing = OVERVIEW_MEASUREMENTS.filter((key) => !measurements.some((m) => m.key === key))
  if (missing.length) console.log(`  not returned: ${missing.join(', ')}`)

  const profiles = measurements.find((m) => m.key === 'CHARGING_PROFILES')?.value as { list?: unknown } | undefined
  for (const p of Array.isArray(profiles?.list) ? profiles.list : []) {
    console.log(`  profile ${String(p?.id)}: enabled=${String(p?.isEnabled)} minSoc=${String(p?.minSoc)}`)
  }

  console.log('Commands this car offers:')
  const commands = Array.isArray(overview.commands) ? (overview.commands as Record<string, unknown>[]) : []
  if (commands.length === 0) console.log('  (none returned)')
  for (const c of commands) {
    const status = c?.status as Record<string, unknown> | undefined
    console.log(`  ${String(c?.key)}: enabled=${String(c?.isEnabled ?? status?.isEnabled)}`)
  }
  console.log('Values:')
  console.log(JSON.stringify(mapPorscheOverview(overview), null, 2))
  console.log('--- End of report ---')
}

async function targetTest(
  read: () => Promise<PorscheOverview>,
  control: PorscheTargetControl,
  vin: string,
  run: typeof runLevelTest | typeof runTargetTest,
  targetPercent: number,
  profileId: string | undefined
): Promise<void> {
  const confirmation = await ask(
    `This sets the car's charging target to ${targetPercent} % for a few minutes. Type go to start: `
  )
  if (confirmation.trim().toLowerCase() !== 'go') {
    console.log('Not started.')
    return
  }
  let aborted = false
  const onInterrupt = () => {
    aborted = true
    console.log('\nStopping early; putting the old target back first. Please wait.')
  }
  process.on('SIGINT', onInterrupt)
  try {
    const result = await run(
      {
        read,
        send: (command, isAborted) => control.send(vin, command, isAborted),
        sleep: async (ms) => {
          for (let left = ms; left > 0 && !aborted; left -= 1000) await sleep(Math.min(left, 1000))
        },
        now: Date.now,
        log: (line) => console.log(`${new Date().toLocaleTimeString('de-DE')}  ${line}`),
        isAborted: () => aborted,
      },
      { targetPercent, profileId }
    )
    console.log('\nResult:', JSON.stringify(result, null, 2))
    if (result.restoreOutcome !== 'NOT_NEEDED') {
      console.log(
        result.restoreOutcome === 'PERFORMED'
          ? `Please check in the Porsche app that the target is ${result.previousPercent} % again.`
          : `COULD NOT CONFIRM THE OLD TARGET. Please set it to ${result.previousPercent} % in the Porsche app.`
      )
    }
  } finally {
    process.off('SIGINT', onInterrupt)
  }
}

async function main(): Promise<number> {
  if (!process.stdin.isTTY) {
    console.log('Run this in a terminal window; it asks for the Porsche login there.')
    return 2
  }
  const email = (await ask('Porsche ID e-mail: ')).trim()
  const password = await ask('Porsche ID password (not shown): ', {
    hidden: true,
  })
  if (!email || !password) {
    console.log('Nothing entered, nothing sent.')
    return 2
  }

  const session = new PorscheSession({
    email,
    password,
    solveCaptcha,
    confirmSkipPasskey,
  })
  const client = new PorscheClient(session)
  const control = new PorscheTargetControl(session)

  console.log('Logging in ...')
  await session.getAccessToken()
  console.log('Login OK.', JSON.stringify(session.tokenInfo()))
  const vin = await pickVehicle(await client.listVehicles())
  if (!vin) {
    console.log('No car selected.')
    return 1
  }

  const read = () => client.getStoredOverview(vin)
  let overview: PorscheOverview
  try {
    overview = await client.getStoredOverview(vin, {
      commands: CHARGING_COMMAND_KEYS,
    })
  } catch (err) {
    if (!(err instanceof IntegrationError) || err.code === 'UNAUTHORIZED') throw err
    console.log(`Reading with the command list failed (${describeFailure(err)}); reading without it.`)
    overview = await read()
  }
  printReport(overview)

  console.log('\nNothing has been changed. Leave this window open to avoid a second login.')
  for (;;) {
    const input = (
      await ask(
        '\n[r] read again  [l <percent>] change the level and put it back  [t <percent>] stop-charging test  [q] quit > '
      )
    )
      .trim()
      .toLowerCase()
    const [action, percent, profileId] = input.split(/\s+/)
    if (action === 'q') return 0
    try {
      if (action === 'r') console.log(describeState(mapPorscheOverview(await read())))
      else if (action === 'l' && percent) await targetTest(read, control, vin, runLevelTest, Number(percent), profileId)
      else if (action === 't' && percent)
        await targetTest(read, control, vin, runTargetTest, Number(percent), profileId)
      else console.log('Please type r, l or t with a percentage, or q.')
    } catch (err) {
      console.log(`Failed: ${describeFailure(err)}`)
    }
  }
}

main()
  .then((code) => process.exit(code))
  .catch((err) => {
    console.log(`Failed: ${describeFailure(err)}`)
    process.exit(1)
  })

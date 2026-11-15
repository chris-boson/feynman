/**
 * One-off, read-only check of the Porsche Connect login and stored vehicle status.
 *
 *   npx vite-node scripts/porsche-check.ts
 *
 * Reads PORSCHE_EMAIL and PORSCHE_PASSWORD (and optionally PORSCHE_VIN) from the environment. Prints a summary
 * without VIN, names, tokens or credentials. Each run is a full Porsche ID login; repeated runs can trigger a captcha.
 */
import { porscheCredentialsFromEnv, mapPorscheOverview } from '../src/lib/integrations/adapters/porsche/adapter'
import { PorscheSession } from '../src/lib/integrations/adapters/porsche/auth'
import {
  CHARGING_COMMAND_KEYS,
  OVERVIEW_MEASUREMENTS,
  PorscheClient,
} from '../src/lib/integrations/adapters/porsche/client'
import { IntegrationError } from '../src/lib/integrations/types'

function fieldNames(value: unknown): string {
  return value && typeof value === 'object' ? Object.keys(value).sort().join(', ') : String(typeof value)
}

async function main(): Promise<number> {
  const credentials = porscheCredentialsFromEnv(process.env)
  if (!credentials) {
    console.log('PORSCHE_EMAIL and PORSCHE_PASSWORD are not both set; nothing was sent. See docs/spikes/taycan.md.')
    return 2
  }

  const session = new PorscheSession(credentials)
  const client = new PorscheClient(session)

  console.log('Logging in to Porsche ID ...')
  await session.getAccessToken()
  console.log('Login OK. Token:', session.tokenInfo())

  const vehicles = await client.listVehicles()
  console.log(`Vehicles on account: ${vehicles.length}`)
  vehicles.forEach((v, i) =>
    console.log(`  [${i}] ${String(v.modelName)} (${String(v.modelType?.year)}, ${String(v.modelType?.engine)})`)
  )

  const wanted = process.env.PORSCHE_VIN?.trim()
  const vehicle = wanted ? vehicles.find((v) => v.vin === wanted) : vehicles.length === 1 ? vehicles[0] : undefined
  if (!vehicle || typeof vehicle.vin !== 'string') {
    console.log('Cannot pick a vehicle: set PORSCHE_VIN when the account has several (or the VIN did not match).')
    return 1
  }

  // Stored overview only (no wakeUpJob); cf= asks which charging commands exist without executing any.
  // If the API rejects the combination, fall back to the plain read so one login still yields the state.
  let overview
  try {
    overview = await client.getStoredOverview(vehicle.vin, { commands: CHARGING_COMMAND_KEYS })
  } catch (err) {
    if (!(err instanceof IntegrationError) || err.code === 'UNAUTHORIZED') throw err
    console.log(`Overview with command list failed (${err.message}); retrying without it.`)
    overview = await client.getStoredOverview(vehicle.vin)
  }

  console.log('\nMeasurements (field names only, no values):')
  const seen = new Set<string>()
  for (const m of overview.measurements ?? []) {
    seen.add(String(m.key))
    console.log(`  ${String(m.key)}: enabled=${String(m.status?.isEnabled)} fields=[${fieldNames(m.value)}]`)
  }
  const missing = OVERVIEW_MEASUREMENTS.filter((k) => !seen.has(k))
  if (missing.length) console.log(`  not returned: ${missing.join(', ')}`)

  console.log('\nCharging commands this car exposes (field names only):')
  const commands = Array.isArray(overview.commands) ? overview.commands : []
  if (commands.length === 0) console.log('  (none returned)')
  for (const c of commands) {
    const cmd = (c ?? {}) as Record<string, unknown>
    const enabled = cmd.isEnabled ?? (cmd.status as Record<string, unknown> | undefined)?.isEnabled
    console.log(`  ${String(cmd.key)}: enabled=${String(enabled)} fields=[${fieldNames(cmd)}]`)
  }

  console.log('\nMapped state:')
  console.log(JSON.stringify(mapPorscheOverview(overview), null, 2))
  return 0
}

main()
  .then((code) => process.exit(code))
  .catch((err) => {
    if (err instanceof IntegrationError) {
      console.log(`Failed: ${err.code} ${err.message}`, err.details?.reason ? `(reason: ${err.details.reason})` : '')
    } else {
      console.log('Failed:', err instanceof Error ? err.name : 'unknown error')
    }
    process.exit(1)
  })

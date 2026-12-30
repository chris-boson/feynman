// @vitest-environment node
import { describe, expect, it, vi } from 'vitest'
import { PorscheTargetControl, planTargetChange } from '@/lib/integrations/adapters/porsche/target-control'
import { runLevelTest, runTargetTest, type TargetTestDeps } from '@/lib/integrations/adapters/porsche/target-test'
import { ErrorCode, IntegrationError } from '@/lib/integrations/types'
import type { PorscheOverview } from '@/lib/integrations/adapters/porsche/types'
import { PLACEHOLDER_VIN, noSleep } from './fixtures'

const m = (key: string, value: Record<string, unknown>) => ({
  key,
  status: { isEnabled: true },
  value,
})

const PROFILES = [
  {
    id: 4,
    name: 'General',
    isEnabled: true,
    minSoc: 25,
    timeSlots: ['keep me'],
  },
  { id: 5, name: 'Home', isEnabled: true, minSoc: 80 },
]

function profileCar(status = 'CHARGING', minSoc = 80): PorscheOverview {
  return {
    measurements: [
      m('BATTERY_LEVEL', { percent: 64 }),
      m('CHARGING_SUMMARY', {
        status,
        mode: 'PROFILE',
        chargingProfile: { minSoC: minSoc },
      }),
      m('CHARGING_PROFILES', {
        list: PROFILES.map((p) => (p.id === 5 ? { ...p, minSoc } : p)),
      }),
    ],
  }
}

const settingsCar: PorscheOverview = {
  measurements: [m('CHARGING_SUMMARY', { status: 'CHARGING', targetSoC: 85 }), m('DEPARTURES', { list: [] })],
}

describe('planTargetChange', () => {
  it('changes only the active profile and sends every other field back untouched', () => {
    const plan = planTargetChange(profileCar(), 50)
    expect(plan.previousPercent).toBe(80)
    expect(plan.change).toEqual({
      key: 'CHARGING_PROFILES_EDIT',
      payload: { list: [PROFILES[0], { ...PROFILES[1], minSoc: 50 }] },
    })
    expect(plan.restore.payload).toEqual({ list: PROFILES })
  })

  it('uses the charging settings on cars with departures', () => {
    const plan = planTargetChange(settingsCar, 50)
    expect(plan.change).toEqual({
      key: 'CHARGING_SETTINGS_EDIT',
      payload: { targetSoc: 50, spin: null },
    })
    expect(plan.restore.payload).toEqual({ targetSoc: 85, spin: null })
  })

  it('refuses to guess between profiles, but accepts an explicit id', () => {
    const ambiguous = profileCar('CHARGING', 25)
    expect(() => planTargetChange(ambiguous, 50)).toThrow(/id 4 \(25 %\), id 5 \(25 %\)/)
    expect(planTargetChange(ambiguous, 50, '4').change.payload).toMatchObject({
      list: [{ id: 4, minSoc: 50 }, { id: 5 }],
    })
  })

  it.each([24, 101, 50.5, NaN])('rejects a target of %s', (target) => {
    expect(() => planTargetChange(profileCar(), target)).toThrow(/whole number/)
  })

  it('refuses when the old target is unknown', () => {
    expect(() => planTargetChange({ measurements: [m('DEPARTURES', {})] }, 50)).toThrow(/could not be restored/)
  })
})

describe('PorscheTargetControl', () => {
  const tokens = { getAccessToken: async () => 'token', invalidate: vi.fn() }
  const command = planTargetChange(settingsCar, 50).change

  function control(results: string[]) {
    const fetchMock = vi.fn<(url: string, init: RequestInit) => Promise<Response>>(async () =>
      Response.json({ status: { id: 'job-1', result: results.shift() } })
    )
    return {
      fetchMock,
      control: new PorscheTargetControl(tokens, {
        fetch: fetchMock as never,
        sleep: noSleep,
      }),
    }
  }

  it('posts the command once and polls until the car has performed it', async () => {
    const { control: c, fetchMock } = control(['ACCEPTED', 'UNKNOWN', 'PERFORMED'])
    await expect(c.send(PLACEHOLDER_VIN, command)).resolves.toBe('PERFORMED')
    expect(fetchMock.mock.calls.map(([, init]) => init.method)).toEqual(['POST', 'GET', 'GET'])
    expect(JSON.parse(String(fetchMock.mock.calls[0][1].body))).toEqual(command)
    expect(fetchMock.mock.calls[1][0]).toMatch(/\/commands\/job-1$/)
  })

  it('reports an error result and gives up after the timeout', async () => {
    await expect(control(['ACCEPTED', 'ERROR']).control.send(PLACEHOLDER_VIN, command)).resolves.toBe('ERROR')
    await expect(control(['ACCEPTED']).control.send(PLACEHOLDER_VIN, command)).resolves.toBe('TIMEOUT')
  })
})

describe('runTargetTest', () => {
  function setup(overrides: Partial<TargetTestDeps> = {}) {
    let target = 80
    let clock = 0
    const send = vi.fn(async (command: { payload: Record<string, unknown> }) => {
      target = (command.payload.list as { minSoc: number }[])[1].minSoc
      return 'PERFORMED' as const
    })
    const deps: TargetTestDeps = {
      read: async () => profileCar(target > 64 ? 'CHARGING' : 'NOT_CHARGING', target),
      send,
      sleep: async (ms) => {
        clock += ms
      },
      now: () => clock,
      log: () => {},
      isAborted: () => false,
      ...overrides,
    }
    return { deps, send: deps.send as typeof send, target: () => target }
  }

  it('sees charging stop and resume, and leaves the old target in place', async () => {
    const { deps, send, target } = setup()
    await expect(runTargetTest(deps, { targetPercent: 50 })).resolves.toEqual({
      previousPercent: 80,
      changeOutcome: 'PERFORMED',
      restoreOutcome: 'PERFORMED',
      stoppedAfterSeconds: 30,
      resumedAfterSeconds: 30,
      finalTargetPercent: 80,
    })
    expect(send).toHaveBeenCalledTimes(2)
    expect(target()).toBe(80)
  })

  it.each([
    ['is not charging', profileCar('NOT_CHARGING'), 50, /charging/],
    ['has less charge than the test target', profileCar(), 70, /below the battery level/],
  ])('sends nothing when the car %s', async (_label, overview, targetPercent, message) => {
    const { deps, send } = setup({ read: async () => overview })
    await expect(runTargetTest(deps, { targetPercent })).rejects.toThrow(message)
    expect(send).not.toHaveBeenCalled()
  })

  it('restores after an interrupt', async () => {
    let aborted = false
    const { deps, target } = setup({ isAborted: () => aborted })
    const sleep = deps.sleep
    deps.sleep = async (ms) => {
      aborted = true
      await sleep(ms)
    }
    await expect(runTargetTest(deps, { targetPercent: 50 })).resolves.toMatchObject({ restoreOutcome: 'PERFORMED' })
    expect(target()).toBe(80)
  })

  const failure = (details?: Record<string, unknown>) =>
    new IntegrationError(ErrorCode.NETWORK_ERROR, 'x', {
      recoverable: true,
      details,
    })

  it('restores when the connection drops during the change, since it may have arrived', async () => {
    const { deps, send } = setup()
    send.mockRejectedValueOnce(failure())
    const result = await runTargetTest(deps, { targetPercent: 50 })
    expect(result).toMatchObject({
      changeOutcome: 'UNKNOWN',
      restoreOutcome: 'PERFORMED',
      finalTargetPercent: 80,
    })
  })

  it('does not send a second command when Porsche rejected the first', async () => {
    const { deps, send } = setup()
    send.mockRejectedValueOnce(failure({ status: 400 }))
    const result = await runTargetTest(deps, { targetPercent: 50 })
    expect(result).toMatchObject({
      changeOutcome: 'REJECTED',
      restoreOutcome: 'NOT_NEEDED',
    })
    expect(send).toHaveBeenCalledTimes(1)
  })

  it('retries a failed restore once and then says so', async () => {
    const { deps, send } = setup()
    send.mockResolvedValueOnce('PERFORMED').mockRejectedValue(failure({ status: 429 }))
    const result = await runTargetTest(deps, { targetPercent: 50 })
    expect(result.restoreOutcome).toBe('FAILED')
    expect(send).toHaveBeenCalledTimes(3)
  })
})

describe('runLevelTest', () => {
  function setup(applies = true) {
    let target = 50
    let clock = 0
    const sent: unknown[] = []
    const deps: TargetTestDeps = {
      read: async () => ({
        measurements: [
          m('BATTERY_LEVEL', { percent: 50 }),
          m('CHARGING_SUMMARY', { status: 'CHARGING_COMPLETED', targetSoC: target }),
          m('CHARGING_SETTINGS', { targetSoc: target }),
          m('DEPARTURES', { list: [] }),
        ],
      }),
      send: async (command) => {
        sent.push(command.payload.targetSoc)
        if (applies) target = command.payload.targetSoc as number
        return 'PERFORMED'
      },
      sleep: async (ms) => {
        clock += ms
      },
      now: () => clock,
      log: () => {},
      isAborted: () => false,
    }
    return { deps, sent }
  }

  it('works while the car is not charging and restores the old target', async () => {
    const { deps, sent } = setup()
    await expect(runLevelTest(deps, { targetPercent: 55 })).resolves.toEqual({
      previousPercent: 50,
      changeOutcome: 'PERFORMED',
      restoreOutcome: 'PERFORMED',
      changeSeenAfterSeconds: 10,
      restoreSeenAfterSeconds: 10,
      finalTargetPercent: 50,
    })
    expect(sent).toEqual([55, 50])
  })

  it('says so when the car ignores the change, and still restores', async () => {
    const { deps, sent } = setup(false)
    const result = await runLevelTest(deps, { targetPercent: 55 })
    expect(result).toMatchObject({ changeSeenAfterSeconds: null, finalTargetPercent: 50 })
    expect(sent).toEqual([55, 50])
  })

  it('sends nothing when the target would not change', async () => {
    const { deps, sent } = setup()
    await expect(runLevelTest(deps, { targetPercent: 50 })).rejects.toThrow(/already/)
    expect(sent).toEqual([])
  })
})

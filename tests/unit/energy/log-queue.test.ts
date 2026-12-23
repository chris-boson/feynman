import { describe, expect, it } from 'vitest'
import { createLogQueue } from '@/lib/energy/log-queue'

const deferred = () => {
  let resolve!: () => void
  const promise = new Promise<void>((r) => (resolve = r))
  return { promise, resolve }
}

describe('createLogQueue', () => {
  it('never runs two downloads at once', async () => {
    const q = createLogQueue()
    let active = 0
    let maxActive = 0
    const task = async () => {
      active++
      maxActive = Math.max(maxActive, active)
      await new Promise((r) => setTimeout(r, 5))
      active--
    }
    await Promise.all([q.run(task, 'background'), q.run(task, 'interactive'), q.run(task, 'background')])
    expect(maxActive).toBe(1)
  })

  it('lets an interactive request jump ahead of waiting background work', async () => {
    const q = createLogQueue()
    const gate = deferred()
    const order: string[] = []
    const first = q.run(async () => {
      await gate.promise
      order.push('bg1')
    }, 'background')
    const bg2 = q.run(async () => void order.push('bg2'), 'background')
    const ui = q.run(async () => void order.push('ui'), 'interactive')
    gate.resolve()
    await Promise.all([first, bg2, ui])
    expect(order).toEqual(['bg1', 'ui', 'bg2'])
  })

  it('keeps going after a failed task', async () => {
    const q = createLogQueue()
    await expect(q.run(async () => Promise.reject(new Error('504')), 'background')).rejects.toThrow('504')
    await expect(q.run(async () => 'ok', 'background')).resolves.toBe('ok')
  })
})

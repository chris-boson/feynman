export type LogPriority = 'interactive' | 'background'

export interface LogQueue {
  run<T>(task: () => Promise<T>, priority: LogPriority): Promise<T>
  readonly busy: boolean
}

// The inverter answers one log download slowly and times out on long ranges, so downloads never overlap.
export function createLogQueue(): LogQueue {
  const waiting: { task: () => Promise<void>; priority: LogPriority }[] = []
  let busy = false

  async function drain() {
    if (busy) return
    busy = true
    try {
      while (waiting.length > 0) {
        const i = waiting.findIndex((w) => w.priority === 'interactive')
        const [next] = waiting.splice(i === -1 ? 0 : i, 1)
        await next.task()
      }
    } finally {
      busy = false
    }
  }

  return {
    run<T>(task: () => Promise<T>, priority: LogPriority): Promise<T> {
      return new Promise<T>((resolve, reject) => {
        waiting.push({ priority, task: () => task().then(resolve, reject) })
        void drain()
      })
    },
    get busy() {
      return busy
    },
  }
}

// Next.js evaluates modules more than once (instrumentation vs. route bundles, hot reload);
// holding singletons on globalThis keeps one manager, registry and event bus per process.
export function globalSingleton<T>(key: string, factory: () => T): T {
  const store = globalThis as unknown as Record<symbol, unknown>
  const symbol = Symbol.for(`feynman:${key}`)
  if (!(symbol in store)) store[symbol] = factory()
  return store[symbol] as T
}

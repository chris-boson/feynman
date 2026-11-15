export interface InstanceSummary {
  id: string
  adapterId: string
  status: string
}

export function pickInstance<T extends InstanceSummary>(instances: T[], adapterId: string): T | null {
  const ofAdapter = instances.filter((i) => i.adapterId === adapterId)
  return ofAdapter.find((i) => i.status === 'connected') ?? ofAdapter[0] ?? null
}

export function isStale(lastUpdated: string | Date | undefined, now: number, staleAfterMs: number): boolean {
  if (!lastUpdated) return true
  return now - new Date(lastUpdated).getTime() > staleAfterMs
}

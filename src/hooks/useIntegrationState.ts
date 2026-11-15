'use client'

import { useEffect, useState } from 'react'
import { isStale, pickInstance, type InstanceSummary } from '@/lib/energy/integration-state'

export type IntegrationViewStatus = 'loading' | 'missing' | 'connected' | 'connecting' | 'disconnected' | 'error'

export interface IntegrationView<T> {
  state: T | null
  status: IntegrationViewStatus
  stale: boolean
  error: string | null
  instanceId: string | null
}

interface Options {
  instanceId?: string
  staleAfterMs?: number
}

const DEFAULT_STALE_AFTER_MS = 30000

export function useIntegrationState<T extends { lastUpdated?: string | Date }>(
  adapterId: string,
  { instanceId: fixedId, staleAfterMs = DEFAULT_STALE_AFTER_MS }: Options = {}
): IntegrationView<T> {
  const [instanceId, setInstanceId] = useState<string | null>(fixedId ?? null)
  const [status, setStatus] = useState<IntegrationViewStatus>('loading')
  const [state, setState] = useState<T | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [now, setNow] = useState(() => Date.now())

  useEffect(() => {
    if (fixedId) return
    let cancelled = false
    fetch('/api/integrations')
      .then((r) => r.json())
      .then((data: { integrations?: InstanceSummary[] }) => {
        if (cancelled) return
        const picked = pickInstance(data.integrations ?? [], adapterId)
        if (picked) setInstanceId(picked.id)
        else setStatus('missing')
      })
      .catch(() => {
        if (!cancelled) setError('Could not load integrations')
      })
    return () => {
      cancelled = true
    }
  }, [adapterId, fixedId])

  useEffect(() => {
    if (!instanceId) return
    const es = new EventSource(`/api/integrations/events?integrationIds=${instanceId}`)

    es.addEventListener('state_update', (e: MessageEvent) => {
      try {
        setState(JSON.parse(e.data).payload as T)
        setError(null)
      } catch {}
    })
    es.addEventListener('connection_changed', (e: MessageEvent) => {
      try {
        const next = JSON.parse(e.data).payload?.status as IntegrationViewStatus | undefined
        if (next) setStatus(next)
      } catch {}
    })
    es.onerror = () => setError('Connection to the server lost')

    return () => es.close()
  }, [instanceId])

  // Polling adapters go quiet instead of reporting each failed poll, so staleness is judged by age.
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 5000)
    return () => clearInterval(timer)
  }, [])

  return {
    state,
    status,
    stale: state !== null && isStale(state.lastUpdated, now, staleAfterMs),
    error,
    instanceId,
  }
}

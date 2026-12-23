'use client'

import { useCallback, useEffect, useState } from 'react'
import type { IntegrationInstance } from '@/lib/integrations/types'
import { IntegrationCard } from './IntegrationCard'
import { AddIntegrationPanel } from './AddIntegrationPanel'
import { EditIntegrationPanel } from './EditIntegrationPanel'

export function IntegrationsList() {
  const [instances, setInstances] = useState<IntegrationInstance[]>([])
  const [loadingIds, setLoadingIds] = useState<Set<string>>(new Set())
  const [panelOpen, setPanelOpen] = useState(false)
  const [editingInstance, setEditingInstance] = useState<IntegrationInstance | null>(null)
  const [fetchError, setFetchError] = useState<string | null>(null)

  const fetchInstances = useCallback(async () => {
    try {
      const res = await fetch('/api/integrations')
      if (!res.ok) throw new Error('Failed to load')
      const data = await res.json()
      setInstances(data.integrations ?? data.instances ?? [])
      setFetchError(null)
    } catch {
      setFetchError('Could not load integrations.')
    }
  }, [])

  useEffect(() => { fetchInstances() }, [fetchInstances])

  const setLoading = (id: string, on: boolean) =>
    setLoadingIds((prev) => {
      const next = new Set(prev)
      if (on) next.add(id)
      else next.delete(id)
      return next
    })

  const handleAdd = async (adapterId: string, displayName: string, config: Record<string, unknown>) => {
    const res = await fetch('/api/integrations', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ adapterId, displayName, config }),
    })
    const data = await res.json()
    if (!res.ok) throw new Error(data.error?.message ?? 'Failed to add integration')
    await fetchInstances()
    // Auto-connect after adding
    const newId: string = data.id
    handleConnect(newId)
  }

  const handleConnect = async (id: string) => {
    setLoading(id, true)
    try {
      await fetch(`/api/integrations/${id}/connect`, { method: 'POST' })
      // Always refresh — the instance carries the error state if connect failed
      await fetchInstances()
    } finally {
      setLoading(id, false)
    }
  }

  const handleDisconnect = async (id: string) => {
    setLoading(id, true)
    try {
      await fetch(`/api/integrations/${id}/disconnect`, { method: 'POST' })
      await fetchInstances()
    } finally {
      setLoading(id, false)
    }
  }

  const handleEdit = async (id: string, displayName: string, config: Record<string, unknown>) => {
    const res = await fetch(`/api/integrations/${id}`, {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ displayName, config }),
    })
    const data = await res.json()
    if (!res.ok) throw new Error(data.error?.message ?? 'Failed to save')
    await fetchInstances()
  }

  const handleDelete = async (id: string) => {
    setLoading(id, true)
    try {
      await fetch(`/api/integrations/${id}`, { method: 'DELETE' })
      setInstances((prev) => prev.filter((i) => i.id !== id))
    } finally {
      setLoading(id, false)
    }
  }

  return (
    <div className="flex flex-col gap-6">
      {/* Header */}
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-2xl font-bold">Integrations</h1>
          <p className="mt-1 text-sm text-muted-foreground">
            Connect your home automation systems to the dashboard.
          </p>
        </div>
        <button
          type="button"
          onClick={() => setPanelOpen(true)}
          className="inline-flex items-center gap-2 rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground hover:bg-primary/90 focus:outline-none focus:ring-2 focus:ring-primary focus:ring-offset-2"
        >
          <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-4 w-4" aria-hidden="true">
            <path d="M5 12h14" /><path d="M12 5v14" />
          </svg>
          Add Integration
        </button>
      </div>

      {/* Error */}
      {fetchError && (
        <p className="rounded-md bg-destructive/10 px-3 py-2 text-sm text-destructive">{fetchError}</p>
      )}

      {/* List */}
      {instances.length === 0 && !fetchError ? (
        <div className="rounded-lg border border-dashed bg-card py-16 text-center">
          <div className="mx-auto mb-4 flex h-12 w-12 items-center justify-center rounded-full bg-muted">
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round" className="h-6 w-6 text-muted-foreground" aria-hidden="true">
              <circle cx="12" cy="12" r="4" />
              <path d="M12 2v4M12 18v4M4.93 4.93l2.83 2.83M16.24 16.24l2.83 2.83M2 12h4M18 12h4M4.93 19.07l2.83-2.83M16.24 7.76l2.83-2.83" />
            </svg>
          </div>
          <h3 className="text-sm font-medium">No integrations yet</h3>
          <p className="mt-1 text-sm text-muted-foreground">
            Add your first integration to start pulling in live data.
          </p>
          <button
            type="button"
            onClick={() => setPanelOpen(true)}
            className="mt-4 inline-flex items-center gap-2 rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground hover:bg-primary/90 focus:outline-none focus:ring-2 focus:ring-primary focus:ring-offset-2"
          >
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-4 w-4" aria-hidden="true">
              <path d="M5 12h14" /><path d="M12 5v14" />
            </svg>
            Add Integration
          </button>
        </div>
      ) : (
        <div className="space-y-3">
          {instances.map((instance) => (
            <IntegrationCard
              key={instance.id}
              instance={instance}
              loading={loadingIds.has(instance.id)}
              onConnect={() => handleConnect(instance.id)}
              onDisconnect={() => handleDisconnect(instance.id)}
              onDelete={() => handleDelete(instance.id)}
              onEdit={() => setEditingInstance(instance)}
            />
          ))}
        </div>
      )}

      <AddIntegrationPanel
        isOpen={panelOpen}
        onClose={() => setPanelOpen(false)}
        onAdd={handleAdd}
      />

      <EditIntegrationPanel
        isOpen={editingInstance !== null}
        instance={editingInstance}
        onClose={() => setEditingInstance(null)}
        onSave={handleEdit}
      />
    </div>
  )
}

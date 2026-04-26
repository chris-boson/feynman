'use client'

import { useEffect, useRef, useState } from 'react'
import type { IntegrationAdapter } from '@/lib/integrations/types'
import { cn } from '@/lib/utils'

interface AddIntegrationPanelProps {
  isOpen: boolean
  onClose: () => void
  onAdd: (adapterId: string, displayName: string, config: Record<string, unknown>) => Promise<void>
}

export function AddIntegrationPanel({ isOpen, onClose, onAdd }: AddIntegrationPanelProps) {
  const panelRef = useRef<HTMLDivElement>(null)
  const [adapters, setAdapters] = useState<IntegrationAdapter[]>([])
  const [selectedAdapter, setSelectedAdapter] = useState<IntegrationAdapter | null>(null)
  const [displayName, setDisplayName] = useState('')
  const [fieldValues, setFieldValues] = useState<Record<string, string>>({})
  const [error, setError] = useState<string | null>(null)
  const [submitting, setSubmitting] = useState(false)

  // Load adapters
  useEffect(() => {
    if (!isOpen) return
    fetch('/api/integrations/adapters')
      .then((r) => r.json())
      .then((d) => setAdapters(d.adapters ?? []))
      .catch(() => {})
  }, [isOpen])

  // Reset when closed
  useEffect(() => {
    if (!isOpen) {
      setSelectedAdapter(null)
      setDisplayName('')
      setFieldValues({})
      setError(null)
    }
  }, [isOpen])

  // Escape to close
  useEffect(() => {
    const handler = (e: KeyboardEvent) => { if (e.key === 'Escape' && isOpen) onClose() }
    document.addEventListener('keydown', handler)
    return () => document.removeEventListener('keydown', handler)
  }, [isOpen, onClose])

  // Click outside to close
  useEffect(() => {
    const handler = (e: MouseEvent) => {
      if (panelRef.current && !panelRef.current.contains(e.target as Node)) onClose()
    }
    if (isOpen) document.addEventListener('mousedown', handler)
    return () => document.removeEventListener('mousedown', handler)
  }, [isOpen, onClose])

  const handleSelectAdapter = (adapter: IntegrationAdapter) => {
    setSelectedAdapter(adapter)
    setDisplayName(adapter.name)
    const defaults: Record<string, string> = {}
    adapter.configSchema.fields.forEach((f) => {
      defaults[f.name] = ''
    })
    setFieldValues(defaults)
    setError(null)
  }

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault()
    if (!selectedAdapter) return
    setError(null)
    setSubmitting(true)

    const config: Record<string, unknown> = {}
    selectedAdapter.configSchema.fields.forEach((f) => {
      const raw = fieldValues[f.name] ?? ''
      if (raw !== '') {
        config[f.name] = f.type === 'number' ? Number(raw) : raw
      }
    })

    try {
      await onAdd(selectedAdapter.id, displayName, config)
      onClose()
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Failed to add integration')
    } finally {
      setSubmitting(false)
    }
  }

  if (!isOpen) return null

  return (
    <>
      <div className="fixed inset-0 z-40 bg-background/80 backdrop-blur-sm" aria-hidden="true" />
      <div
        ref={panelRef}
        role="dialog"
        aria-modal="true"
        aria-label="Add integration"
        tabIndex={-1}
        className={cn(
          'fixed right-0 top-0 z-50 h-full w-full max-w-md',
          'overflow-y-auto border-l bg-background shadow-lg focus:outline-none'
        )}
      >
        {/* Header */}
        <div className="sticky top-0 flex items-center justify-between border-b bg-background px-6 py-4">
          <div>
            <h2 className="text-lg font-semibold">Add Integration</h2>
            <p className="text-sm text-muted-foreground">
              {selectedAdapter ? selectedAdapter.name : 'Choose an integration to add'}
            </p>
          </div>
          <button type="button" onClick={onClose} className="rounded-md p-2 hover:bg-muted" aria-label="Close">
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-5 w-5" aria-hidden="true">
              <path d="M18 6 6 18" /><path d="m6 6 12 12" />
            </svg>
          </button>
        </div>

        <div className="p-6">
          {!selectedAdapter ? (
            /* Adapter picker */
            <div className="space-y-2">
              {adapters.filter((a) => a.id !== 'mock').map((adapter) => (
                <button
                  key={adapter.id}
                  type="button"
                  onClick={() => handleSelectAdapter(adapter)}
                  className="w-full rounded-lg border bg-card px-4 py-3 text-left hover:bg-muted transition-colors focus:outline-none focus:ring-2 focus:ring-primary"
                >
                  <div className="font-medium">{adapter.name}</div>
                  {adapter.description && (
                    <div className="mt-0.5 text-sm text-muted-foreground">{adapter.description}</div>
                  )}
                  <div className="mt-1 text-xs text-muted-foreground capitalize">{adapter.category}</div>
                </button>
              ))}
              {adapters.filter((a) => a.id !== 'mock').length === 0 && (
                <p className="text-sm text-muted-foreground">Loading adapters…</p>
              )}
            </div>
          ) : (
            /* Config form */
            <form onSubmit={handleSubmit} className="space-y-4">
              <button
                type="button"
                onClick={() => setSelectedAdapter(null)}
                className="inline-flex items-center gap-1 text-sm text-muted-foreground hover:text-foreground"
              >
                <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-3.5 w-3.5" aria-hidden="true">
                  <path d="M15 18l-6-6 6-6" />
                </svg>
                Back
              </button>

              {/* Display name */}
              <div className="space-y-1.5">
                <label className="text-sm font-medium" htmlFor="displayName">Name</label>
                <input
                  id="displayName"
                  type="text"
                  value={displayName}
                  onChange={(e) => setDisplayName(e.target.value)}
                  required
                  className="w-full rounded-md border bg-background px-3 py-2 text-sm placeholder:text-muted-foreground focus:outline-none focus:ring-2 focus:ring-primary"
                  placeholder="My Integration"
                />
              </div>

              {/* Dynamic config fields */}
              {selectedAdapter.configSchema.fields.map((field) => (
                <div key={field.name} className="space-y-1.5">
                  <label className="text-sm font-medium" htmlFor={`field-${field.name}`}>
                    {field.label}
                    {field.required && <span className="ml-0.5 text-destructive" aria-hidden="true">*</span>}
                  </label>
                  <input
                    id={`field-${field.name}`}
                    type={field.sensitive ? 'password' : field.type === 'number' ? 'number' : 'text'}
                    value={fieldValues[field.name] ?? ''}
                    onChange={(e) => setFieldValues((prev) => ({ ...prev, [field.name]: e.target.value }))}
                    required={field.required}
                    autoComplete={field.sensitive ? 'new-password' : undefined}
                    className="w-full rounded-md border bg-background px-3 py-2 text-sm placeholder:text-muted-foreground focus:outline-none focus:ring-2 focus:ring-primary"
                    placeholder={field.description}
                  />
                  {field.description && (
                    <p className="text-xs text-muted-foreground">{field.description}</p>
                  )}
                </div>
              ))}

              {error && (
                <p className="rounded-md bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</p>
              )}

              <div className="flex gap-2 pt-2">
                <button
                  type="submit"
                  disabled={submitting || !displayName.trim()}
                  className="flex-1 rounded-md bg-primary py-2 text-sm font-medium text-primary-foreground hover:bg-primary/90 disabled:cursor-not-allowed disabled:opacity-50 focus:outline-none focus:ring-2 focus:ring-primary focus:ring-offset-1"
                >
                  {submitting ? 'Adding…' : 'Add Integration'}
                </button>
                <button
                  type="button"
                  onClick={onClose}
                  className="rounded-md border px-4 py-2 text-sm hover:bg-muted focus:outline-none focus:ring-2 focus:ring-ring"
                >
                  Cancel
                </button>
              </div>
            </form>
          )}
        </div>
      </div>
    </>
  )
}

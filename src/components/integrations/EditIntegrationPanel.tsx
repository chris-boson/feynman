'use client'

import { useEffect, useRef, useState } from 'react'
import type { IntegrationAdapter, IntegrationInstance } from '@/lib/integrations/types'
import { cn } from '@/lib/utils'

interface EditIntegrationPanelProps {
  isOpen: boolean
  instance: IntegrationInstance | null
  onClose: () => void
  onSave: (id: string, displayName: string, config: Record<string, unknown>) => Promise<void>
}

export function EditIntegrationPanel({ isOpen, instance, onClose, onSave }: EditIntegrationPanelProps) {
  const panelRef = useRef<HTMLDivElement>(null)
  const [adapter, setAdapter] = useState<IntegrationAdapter | null>(null)
  const [displayName, setDisplayName] = useState('')
  const [fieldValues, setFieldValues] = useState<Record<string, string>>({})
  const [error, setError] = useState<string | null>(null)
  const [submitting, setSubmitting] = useState(false)

  // Load adapter schema and prefill form when instance changes
  useEffect(() => {
    if (!isOpen || !instance) return
    setDisplayName(instance.displayName)
    setError(null)

    fetch('/api/integrations/adapters')
      .then((r) => r.json())
      .then((d) => {
        const found: IntegrationAdapter | undefined = (d.adapters ?? []).find(
          (a: IntegrationAdapter) => a.id === instance.adapterId
        )
        if (!found) return
        setAdapter(found)

        const defaults: Record<string, string> = {}
        found.configSchema.fields.forEach((f) => {
          const current = instance.config[f.name]
          // Don't pre-fill redacted sensitive fields
          defaults[f.name] = current === '[CONFIGURED]' ? '' : (current != null ? String(current) : '')
        })
        setFieldValues(defaults)
      })
      .catch(() => {})
  }, [isOpen, instance])

  // Reset on close
  useEffect(() => {
    if (!isOpen) {
      setAdapter(null)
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

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault()
    if (!instance || !adapter) return
    setError(null)
    setSubmitting(true)

    const config: Record<string, unknown> = {}
    adapter.configSchema.fields.forEach((f) => {
      const raw = fieldValues[f.name] ?? ''
      if (raw !== '') {
        config[f.name] = f.type === 'number' ? Number(raw) : raw
      }
    })

    try {
      await onSave(instance.id, displayName, config)
      onClose()
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Failed to save')
    } finally {
      setSubmitting(false)
    }
  }

  if (!isOpen || !instance) return null

  return (
    <>
      <div className="fixed inset-0 z-40 bg-background/80 backdrop-blur-sm" aria-hidden="true" />
      <div
        ref={panelRef}
        role="dialog"
        aria-modal="true"
        aria-label="Edit integration"
        tabIndex={-1}
        className={cn(
          'fixed right-0 top-0 z-50 h-full w-full max-w-md',
          'overflow-y-auto border-l bg-background shadow-lg focus:outline-none'
        )}
      >
        <div className="sticky top-0 flex items-center justify-between border-b bg-background px-6 py-4">
          <div>
            <h2 className="text-lg font-semibold">Edit Integration</h2>
            <p className="text-sm text-muted-foreground">{instance.displayName}</p>
          </div>
          <button type="button" onClick={onClose} className="rounded-md p-2 hover:bg-muted" aria-label="Close">
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-5 w-5" aria-hidden="true">
              <path d="M18 6 6 18" /><path d="m6 6 12 12" />
            </svg>
          </button>
        </div>

        <div className="p-6">
          {!adapter ? (
            <div className="space-y-3">
              {[...Array(3)].map((_, i) => (
                <div key={i} className="h-10 animate-pulse rounded-md bg-muted" />
              ))}
            </div>
          ) : (
            <form onSubmit={handleSubmit} className="space-y-4">
              <div className="space-y-1.5">
                <label className="text-sm font-medium" htmlFor="editDisplayName">Name</label>
                <input
                  id="editDisplayName"
                  type="text"
                  value={displayName}
                  onChange={(e) => setDisplayName(e.target.value)}
                  required
                  className="w-full rounded-md border bg-background px-3 py-2 text-sm placeholder:text-muted-foreground focus:outline-none focus:ring-2 focus:ring-primary"
                  placeholder="My Integration"
                />
              </div>

              {adapter.configSchema.fields.map((field) => (
                <div key={field.name} className="space-y-1.5">
                  <label className="text-sm font-medium" htmlFor={`edit-field-${field.name}`}>
                    {field.label}
                    {field.required && <span className="ml-0.5 text-destructive" aria-hidden="true">*</span>}
                  </label>
                  <input
                    id={`edit-field-${field.name}`}
                    type={field.sensitive ? 'password' : field.type === 'number' ? 'number' : 'text'}
                    value={fieldValues[field.name] ?? ''}
                    onChange={(e) => setFieldValues((prev) => ({ ...prev, [field.name]: e.target.value }))}
                    required={field.required && !field.sensitive}
                    autoComplete={field.sensitive ? 'new-password' : undefined}
                    className="w-full rounded-md border bg-background px-3 py-2 text-sm placeholder:text-muted-foreground focus:outline-none focus:ring-2 focus:ring-primary"
                    placeholder={field.sensitive ? '(unchanged)' : field.description}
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
                  {submitting ? 'Saving…' : 'Save Changes'}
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

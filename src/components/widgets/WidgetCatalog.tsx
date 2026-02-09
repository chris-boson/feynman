'use client'

import { useEffect, useRef } from 'react'
import type { WidgetCatalogProps, WidgetType, WidgetCategory } from '@/lib/widget-types'
import { getAllWidgets, getWidgetsByCategory } from './registry'
import { WidgetCard } from './WidgetCard'
import { cn } from '@/lib/utils'

const CATEGORIES: { value: WidgetCategory; label: string }[] = [
  { value: 'info', label: 'Information' },
  { value: 'energy', label: 'Energy' },
  { value: 'environment', label: 'Environment' },
  { value: 'controls', label: 'Controls' },
]

export function WidgetCatalog({ isOpen, onClose, onSelectWidget }: WidgetCatalogProps) {
  const panelRef = useRef<HTMLDivElement>(null)
  const widgets = getAllWidgets()

  // Close on escape key
  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && isOpen) {
        onClose()
      }
    }

    document.addEventListener('keydown', handleKeyDown)
    return () => document.removeEventListener('keydown', handleKeyDown)
  }, [isOpen, onClose])

  // Close when clicking outside
  useEffect(() => {
    const handleClickOutside = (e: MouseEvent) => {
      if (panelRef.current && !panelRef.current.contains(e.target as Node)) {
        onClose()
      }
    }

    if (isOpen) {
      document.addEventListener('mousedown', handleClickOutside)
    }
    return () => document.removeEventListener('mousedown', handleClickOutside)
  }, [isOpen, onClose])

  // Focus trap
  useEffect(() => {
    if (isOpen && panelRef.current) {
      panelRef.current.focus()
    }
  }, [isOpen])

  const handleSelectWidget = (type: WidgetType) => {
    onSelectWidget(type)
    onClose()
  }

  // Group widgets by category
  const widgetsByCategory = CATEGORIES.map((category) => ({
    ...category,
    widgets: getWidgetsByCategory(category.value),
  })).filter((category) => category.widgets.length > 0)

  if (!isOpen) return null

  return (
    <>
      {/* Backdrop */}
      <div
        className="fixed inset-0 z-40 bg-background/80 backdrop-blur-sm"
        aria-hidden="true"
      />

      {/* Panel */}
      <div
        ref={panelRef}
        role="dialog"
        aria-modal="true"
        aria-label="Widget catalog"
        tabIndex={-1}
        className={cn(
          'fixed right-0 top-0 z-50 h-full w-full max-w-md',
          'overflow-y-auto border-l bg-background shadow-lg',
          'focus:outline-none'
        )}
      >
        {/* Header */}
        <div className="sticky top-0 flex items-center justify-between border-b bg-background px-6 py-4">
          <div>
            <h2 className="text-lg font-semibold">Add Widget</h2>
            <p className="text-sm text-muted-foreground">
              {widgets.length} widget{widgets.length !== 1 ? 's' : ''} available
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-md p-2 hover:bg-muted"
            aria-label="Close widget catalog"
          >
            <svg
              xmlns="http://www.w3.org/2000/svg"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2"
              strokeLinecap="round"
              strokeLinejoin="round"
              className="h-5 w-5"
            >
              <path d="M18 6 6 18" />
              <path d="m6 6 12 12" />
            </svg>
          </button>
        </div>

        {/* Content */}
        <div className="p-6">
          {widgetsByCategory.length === 0 ? (
            <div className="text-center text-muted-foreground">
              No widgets available
            </div>
          ) : (
            <div className="space-y-6">
              {widgetsByCategory.map((category) => (
                <div key={category.value}>
                  <h3 className="mb-3 text-sm font-medium text-muted-foreground">
                    {category.label}
                  </h3>
                  <div className="space-y-2">
                    {category.widgets.map((widget) => (
                      <WidgetCard
                        key={widget.type}
                        definition={widget}
                        onClick={() => handleSelectWidget(widget.type)}
                      />
                    ))}
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>
    </>
  )
}

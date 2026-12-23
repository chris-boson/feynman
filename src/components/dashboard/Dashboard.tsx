'use client'

import { useState } from 'react'
import { useDashboardStore } from '@/stores/dashboard-store'
import type { WidgetType } from '@/lib/widget-types'
import { DashboardGrid } from './DashboardGrid'
import { DashboardToolbar } from './DashboardToolbar'
import { EmptyState } from './EmptyState'
import { WidgetCatalog } from '@/components/widgets/WidgetCatalog'

// Import widgets to register them
import '@/components/widgets'

interface DashboardProps {
  isEditing?: boolean
}

export function Dashboard({ isEditing = true }: DashboardProps) {
  const [catalogOpen, setCatalogOpen] = useState(false)
  const widgetCount = useDashboardStore(
    (state) => Object.keys(state.widgets).length
  )
  const addWidget = useDashboardStore((state) => state.addWidget)

  const handleOpenCatalog = () => {
    setCatalogOpen(true)
  }

  const handleCloseCatalog = () => {
    setCatalogOpen(false)
  }

  const handleSelectWidget = (type: WidgetType) => {
    addWidget(type)
  }

  return (
    <div className="flex flex-col gap-4" role="main" aria-label="Dashboard">
      {/* Header */}
      <header className="flex items-center justify-between">
        <h1 className="text-2xl font-bold">Dashboard</h1>
        <div className="flex items-center gap-1 sm:gap-4">
          {widgetCount > 0 && <DashboardToolbar />}
          {widgetCount > 0 && (
            <button
              type="button"
              onClick={handleOpenCatalog}
              className="inline-flex items-center gap-2 rounded-md bg-primary p-3 sm:px-4 sm:py-2 text-sm font-medium text-primary-foreground hover:bg-primary/90 focus:outline-none focus:ring-2 focus:ring-primary focus:ring-offset-2"
              aria-label="Add widget to dashboard"
            >
              <svg
                xmlns="http://www.w3.org/2000/svg"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="2"
                strokeLinecap="round"
                strokeLinejoin="round"
                className="h-4 w-4"
                aria-hidden="true"
              >
                <path d="M5 12h14" />
                <path d="M12 5v14" />
              </svg>
              <span className="hidden sm:inline">Add Widget</span>
            </button>
          )}
        </div>
      </header>

      {/* Content */}
      <section aria-label="Widget grid">
        {widgetCount === 0 ? (
          <EmptyState onAddWidget={handleOpenCatalog} />
        ) : (
          <DashboardGrid isEditing={isEditing} />
        )}
      </section>

      {/* Widget Catalog */}
      <WidgetCatalog
        isOpen={catalogOpen}
        onClose={handleCloseCatalog}
        onSelectWidget={handleSelectWidget}
      />
    </div>
  )
}

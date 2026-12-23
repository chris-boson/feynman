'use client'

import { useDashboardStore } from '@/stores/dashboard-store'
import { cn } from '@/lib/utils'

export function DashboardToolbar() {
  const canUndo = useDashboardStore((state) => state.canUndo())
  const canRedo = useDashboardStore((state) => state.canRedo())
  const undo = useDashboardStore((state) => state.undo)
  const redo = useDashboardStore((state) => state.redo)
  const resetDashboard = useDashboardStore((state) => state.resetDashboard)

  return (
    <div className="flex items-center gap-2">
      {/* Undo */}
      <button
        type="button"
        onClick={undo}
        disabled={!canUndo}
        className={cn(
          'rounded-md p-3 transition-colors sm:p-2',
          canUndo
            ? 'hover:bg-muted text-foreground'
            : 'text-muted-foreground/50 cursor-not-allowed'
        )}
        aria-label="Undo"
        title="Undo (Ctrl+Z)"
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
        >
          <path d="M3 7v6h6" />
          <path d="M21 17a9 9 0 0 0-9-9 9 9 0 0 0-6 2.3L3 13" />
        </svg>
      </button>

      {/* Redo */}
      <button
        type="button"
        onClick={redo}
        disabled={!canRedo}
        className={cn(
          'rounded-md p-3 transition-colors sm:p-2',
          canRedo
            ? 'hover:bg-muted text-foreground'
            : 'text-muted-foreground/50 cursor-not-allowed'
        )}
        aria-label="Redo"
        title="Redo (Ctrl+Shift+Z)"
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
        >
          <path d="M21 7v6h-6" />
          <path d="M3 17a9 9 0 0 1 9-9 9 9 0 0 1 6 2.3l3 2.7" />
        </svg>
      </button>

      <div className="mx-1 h-4 w-px sm:mx-2 bg-border" />

      {/* Reset */}
      <button
        type="button"
        onClick={() => {
          if (confirm('Are you sure you want to reset the dashboard? This will remove all widgets.')) {
            resetDashboard()
          }
        }}
        className="rounded-md p-3 text-muted-foreground transition-colors hover:bg-destructive/10 hover:text-destructive sm:p-2"
        aria-label="Reset dashboard"
        title="Reset dashboard"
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
        >
          <path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8" />
          <path d="M21 3v5h-5" />
          <path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16" />
          <path d="M8 16H3v5" />
        </svg>
      </button>
    </div>
  )
}

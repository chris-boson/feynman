'use client'

import type { WidgetProps } from '@/lib/widget-types'

/**
 * Placeholder widget for testing the widget system.
 * Displays a simple placeholder with the widget ID.
 */
export function PlaceholderWidget({ widget }: WidgetProps) {
  return (
    <div className="flex h-full w-full flex-col items-center justify-center p-4">
      <div className="text-center">
        <p className="text-sm font-medium text-muted-foreground">
          Placeholder Widget
        </p>
        <p className="mt-1 text-xs text-muted-foreground/60">
          ID: {widget.id.split('-').slice(-2).join('-')}
        </p>
      </div>
    </div>
  )
}

/**
 * Icon for the placeholder widget in the catalog.
 */
export function PlaceholderIcon({ className }: { className?: string }) {
  return (
    <svg
      xmlns="http://www.w3.org/2000/svg"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
    >
      <rect width="18" height="18" x="3" y="3" rx="2" />
      <path d="M3 9h18" />
      <path d="M9 21V9" />
    </svg>
  )
}

'use client'

import type { WidgetFrameProps } from '@/lib/widget-types'
import { cn } from '@/lib/utils'

export function WidgetFrame({
  widget,
  definition,
  isEditing,
  onRemove,
  children,
}: WidgetFrameProps) {
  return (
    <div
      className={cn(
        'h-full w-full overflow-hidden rounded-lg border bg-card text-card-foreground shadow-sm',
        isEditing && 'ring-2 ring-transparent hover:ring-primary/20'
      )}
      data-widget-id={widget.id}
      data-widget-type={widget.type}
    >
      {/* Widget Header */}
      <div
        className={cn(
          'widget-drag-handle flex items-center justify-between border-b px-3 py-2',
          isEditing && 'cursor-move'
        )}
      >
        <div className="flex items-center gap-2">
          <definition.icon className="h-4 w-4 text-muted-foreground" />
          <span className="text-sm font-medium">{definition.name}</span>
        </div>

        {isEditing && (
          <button
            type="button"
            onClick={(e) => {
              e.stopPropagation()
              onRemove()
            }}
            className="rounded p-1 text-muted-foreground hover:bg-destructive/10 hover:text-destructive"
            aria-label={`Remove ${definition.name} widget`}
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
              <path d="M18 6 6 18" />
              <path d="m6 6 12 12" />
            </svg>
          </button>
        )}
      </div>

      {/* Widget Content */}
      <div className="h-[calc(100%-41px)] overflow-auto">{children}</div>
    </div>
  )
}

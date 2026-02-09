'use client'

import type { WidgetDefinition } from '@/lib/widget-types'
import { cn } from '@/lib/utils'

interface WidgetCardProps {
  definition: WidgetDefinition
  onClick: () => void
}

export function WidgetCard({ definition, onClick }: WidgetCardProps) {
  return (
    <button
      type="button"
      onClick={onClick}
      className={cn(
        'flex w-full flex-col items-start gap-2 rounded-lg border p-4 text-left',
        'transition-colors hover:bg-accent hover:text-accent-foreground',
        'focus:outline-none focus:ring-2 focus:ring-primary focus:ring-offset-2'
      )}
    >
      <div className="flex items-center gap-3">
        <div className="flex h-10 w-10 items-center justify-center rounded-md bg-primary/10">
          <definition.icon className="h-5 w-5 text-primary" />
        </div>
        <div>
          <h3 className="font-medium">{definition.name}</h3>
          <p className="text-sm text-muted-foreground">
            {definition.description}
          </p>
        </div>
      </div>
      <div className="flex items-center gap-2 text-xs text-muted-foreground">
        <span className="rounded bg-muted px-2 py-0.5">{definition.category}</span>
        <span>
          {definition.defaultSize.w}×{definition.defaultSize.h}
        </span>
      </div>
    </button>
  )
}

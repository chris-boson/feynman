'use client'

import { useCallback } from 'react'
import type { Breakpoint, WidgetLayout, ResponsiveLayouts } from '@/lib/widget-types'
import { getColumnsForBreakpoint } from '@/lib/layout-utils'

/**
 * Hook for syncing layout changes across breakpoints.
 * When a widget is moved/resized at one breakpoint, proportionally update other breakpoints.
 */
export function useResponsiveSync() {
  /**
   * Sync a single widget's layout change across all breakpoints.
   * Maintains relative positioning and scales dimensions appropriately.
   */
  const syncLayoutChange = useCallback(
    (
      widgetId: string,
      changedLayout: WidgetLayout,
      changedBreakpoint: Breakpoint,
      currentLayouts: ResponsiveLayouts
    ): Partial<ResponsiveLayouts> => {
      const breakpoints: Breakpoint[] = ['lg', 'md', 'sm', 'xs']
      const changedCols = getColumnsForBreakpoint(changedBreakpoint)

      const updates: Partial<ResponsiveLayouts> = {}

      for (const bp of breakpoints) {
        if (bp === changedBreakpoint) continue

        const targetCols = getColumnsForBreakpoint(bp)
        const existingLayout = currentLayouts[bp].find((l) => l.i === widgetId)
        if (!existingLayout) continue

        // Calculate proportional position
        const xRatio = changedLayout.x / changedCols
        const newX = Math.round(xRatio * targetCols)

        // Scale width proportionally, but ensure it fits
        const wRatio = changedLayout.w / changedCols
        const newW = Math.max(1, Math.min(Math.round(wRatio * targetCols), targetCols - newX))

        // Keep height the same across breakpoints
        const newH = changedLayout.h

        const newLayout: WidgetLayout = {
          ...existingLayout,
          x: Math.max(0, newX),
          y: changedLayout.y,
          w: newW,
          h: newH,
        }

        // Update the layouts array for this breakpoint
        updates[bp] = currentLayouts[bp].map((l) =>
          l.i === widgetId ? newLayout : l
        )
      }

      return updates
    },
    []
  )

  return { syncLayoutChange }
}

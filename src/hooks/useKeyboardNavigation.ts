'use client'

import { useCallback, useEffect, useRef } from 'react'
import { useDashboardStore } from '@/stores/dashboard-store'
import type { Breakpoint, WidgetLayout, ResponsiveLayouts } from '@/lib/widget-types'

interface UseKeyboardNavigationOptions {
  enabled?: boolean
}

/**
 * Hook for keyboard navigation and widget management.
 * Supports arrow keys for focus, Ctrl+Arrow for moving widgets, Delete for removal.
 */
export function useKeyboardNavigation({ enabled = true }: UseKeyboardNavigationOptions = {}) {
  const focusedWidgetRef = useRef<string | null>(null)

  const widgets = useDashboardStore((state) => state.widgets)
  const layouts = useDashboardStore((state) => state.layouts)
  const currentBreakpoint = useDashboardStore((state) => state.currentBreakpoint)
  const removeWidget = useDashboardStore((state) => state.removeWidget)
  const updateLayouts = useDashboardStore((state) => state.updateLayouts)

  const setFocusedWidget = useCallback((widgetId: string | null) => {
    focusedWidgetRef.current = widgetId

    if (widgetId) {
      const element = document.querySelector(`[data-widget-id="${widgetId}"]`)
      if (element instanceof HTMLElement) {
        element.focus()
      }
    }
  }, [])

  const moveWidget = useCallback(
    (widgetId: string, dx: number, dy: number) => {
      const currentLayouts = layouts[currentBreakpoint]
      const widgetLayout = currentLayouts.find((l) => l.i === widgetId)
      if (!widgetLayout) return

      const newLayout: WidgetLayout = {
        ...widgetLayout,
        x: Math.max(0, widgetLayout.x + dx),
        y: Math.max(0, widgetLayout.y + dy),
      }

      const newLayouts = currentLayouts.map((l) =>
        l.i === widgetId ? newLayout : l
      )

      updateLayouts(currentBreakpoint, newLayouts)
    },
    [layouts, currentBreakpoint, updateLayouts]
  )

  const handleKeyDown = useCallback(
    (event: KeyboardEvent) => {
      if (!enabled || !focusedWidgetRef.current) return

      const widgetId = focusedWidgetRef.current
      const hasModifier = event.ctrlKey || event.metaKey

      switch (event.key) {
        case 'ArrowUp':
          if (hasModifier) {
            event.preventDefault()
            moveWidget(widgetId, 0, -1)
          }
          break
        case 'ArrowDown':
          if (hasModifier) {
            event.preventDefault()
            moveWidget(widgetId, 0, 1)
          }
          break
        case 'ArrowLeft':
          if (hasModifier) {
            event.preventDefault()
            moveWidget(widgetId, -1, 0)
          }
          break
        case 'ArrowRight':
          if (hasModifier) {
            event.preventDefault()
            moveWidget(widgetId, 1, 0)
          }
          break
        case 'Delete':
        case 'Backspace':
          if (!event.ctrlKey && !event.metaKey) {
            event.preventDefault()
            removeWidget(widgetId)
            setFocusedWidget(null)
          }
          break
        case 'Escape':
          setFocusedWidget(null)
          break
      }
    },
    [enabled, moveWidget, removeWidget, setFocusedWidget]
  )

  useEffect(() => {
    if (!enabled) return

    document.addEventListener('keydown', handleKeyDown)
    return () => document.removeEventListener('keydown', handleKeyDown)
  }, [enabled, handleKeyDown])

  return {
    focusedWidget: focusedWidgetRef.current,
    setFocusedWidget,
    moveWidget,
  }
}

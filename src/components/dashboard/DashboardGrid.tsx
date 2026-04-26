'use client'

import { useState, useEffect, useCallback, useRef } from 'react'
import type { Breakpoint, ResponsiveLayouts, WidgetLayout } from '@/lib/widget-types'
import { useDashboardStore } from '@/stores/dashboard-store'
import { getWidgetDefinition } from '@/components/widgets/registry'
import { WidgetFrame } from './WidgetFrame'

type Layout = WidgetLayout
type Layouts = { [key: string]: Layout[] }

// Grid configuration
const BREAKPOINTS = { lg: 1200, md: 996, sm: 768, xs: 480 }
const COLS = { lg: 12, md: 10, sm: 6, xs: 4 }
const ROW_HEIGHT = 80
const MARGIN: [number, number] = [16, 16]

interface DashboardGridProps {
  isEditing?: boolean
}

export function DashboardGrid({ isEditing = true }: DashboardGridProps) {
  const [mounted, setMounted] = useState(false)
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const [GridComponent, setGridComponent] = useState<any>(null)
  const saveTimeoutRef = useRef<NodeJS.Timeout | null>(null)

  const widgetsMap = useDashboardStore((state) => state.widgets)
  const widgets = Object.values(widgetsMap)
  const layouts = useDashboardStore((state) => state.layouts)
  const updateAllLayouts = useDashboardStore((state) => state.updateAllLayouts)
  const setCurrentBreakpoint = useDashboardStore(
    (state) => state.setCurrentBreakpoint
  )
  const setDragging = useDashboardStore((state) => state.setDragging)
  const setResizing = useDashboardStore((state) => state.setResizing)
  const removeWidget = useDashboardStore((state) => state.removeWidget)
  const updateWidgetConfig = useDashboardStore(
    (state) => state.updateWidgetConfig
  )

  useEffect(() => {
    // Dynamically import react-grid-layout only on the client
    import('react-grid-layout').then((RGL) => {
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      const mod = RGL as any
      // v2+: ResponsiveGridLayout is already width-aware; WidthProvider was removed
      setGridComponent(() => mod.ResponsiveGridLayout ?? mod.default?.ResponsiveGridLayout)
      setMounted(true)
    })

    return () => {
      if (saveTimeoutRef.current) {
        clearTimeout(saveTimeoutRef.current)
      }
    }
  }, [])

  const handleLayoutChange = useCallback(
    (_currentLayout: Layout[], allLayouts: Layouts) => {
      // Debounce persistence
      if (saveTimeoutRef.current) {
        clearTimeout(saveTimeoutRef.current)
      }

      saveTimeoutRef.current = setTimeout(() => {
        updateAllLayouts(allLayouts as unknown as Partial<ResponsiveLayouts>)
      }, 500)
    },
    [updateAllLayouts]
  )

  const handleBreakpointChange = useCallback(
    (newBreakpoint: string) => {
      setCurrentBreakpoint(newBreakpoint as Breakpoint)
    },
    [setCurrentBreakpoint]
  )

  const handleDragStart = useCallback(() => {
    setDragging(true)
  }, [setDragging])

  const handleDragStop = useCallback(() => {
    setDragging(false)
  }, [setDragging])

  const handleResizeStart = useCallback(() => {
    setResizing(true)
  }, [setResizing])

  const handleResizeStop = useCallback(() => {
    setResizing(false)
  }, [setResizing])

  const handleRemoveWidget = useCallback(
    (id: string) => {
      removeWidget(id)
    },
    [removeWidget]
  )

  const handleConfigChange = useCallback(
    (id: string, config: Partial<Record<string, unknown>>) => {
      updateWidgetConfig(id, config)
    },
    [updateWidgetConfig]
  )

  // SSR handling - show skeleton until client-side mounted
  if (!mounted || !GridComponent) {
    return (
      <div className="min-h-[400px] animate-pulse rounded-lg bg-muted/50" />
    )
  }

  const ResponsiveGridLayout = GridComponent

  return (
    <ResponsiveGridLayout
      className="layout"
      layouts={layouts as unknown as Layouts}
      breakpoints={BREAKPOINTS}
      cols={COLS}
      rowHeight={ROW_HEIGHT}
      margin={MARGIN}
      containerPadding={[16, 16]}
      isDraggable={isEditing}
      isResizable={isEditing}
      draggableHandle=".widget-drag-handle"
      resizeHandles={['se', 'sw', 'ne', 'nw']}
      onLayoutChange={handleLayoutChange}
      onBreakpointChange={handleBreakpointChange}
      onDragStart={handleDragStart}
      onDragStop={handleDragStop}
      onResizeStart={handleResizeStart}
      onResizeStop={handleResizeStop}
      useCSSTransforms={true}
    >
      {widgets.map((widget) => {
        const definition = getWidgetDefinition(widget.type)
        if (!definition) return null

        const WidgetComponent = definition.component

        return (
          <div key={widget.id}>
            <WidgetFrame
              widget={widget}
              definition={definition}
              isEditing={isEditing}
              onRemove={() => handleRemoveWidget(widget.id)}
              onConfigChange={(config) => handleConfigChange(widget.id, config)}
            >
              <WidgetComponent
                widget={widget}
                isEditing={isEditing}
                onConfigChange={(config) =>
                  handleConfigChange(widget.id, config)
                }
              />
            </WidgetFrame>
          </div>
        )
      })}
    </ResponsiveGridLayout>
  )
}

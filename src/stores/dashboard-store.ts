import { create } from 'zustand'
import { persist, createJSONStorage } from 'zustand/middleware'
import { immer } from 'zustand/middleware/immer'
import type {
  Widget,
  WidgetType,
  WidgetLayout,
  ResponsiveLayouts,
  Breakpoint,
  DashboardState,
  DashboardActions,
} from '@/lib/widget-types'
import { getWidgetDefinition } from '@/components/widgets/registry'
import {
  findNextAvailablePosition,
  adjustSizeForBreakpoint,
} from '@/lib/layout-utils'

const STORAGE_KEY = 'feynman-dashboard-v1'

// =============================================================================
// Default State
// =============================================================================

const defaultState: Omit<
  DashboardState,
  'isDragging' | 'isResizing' | 'history'
> = {
  widgets: {},
  layouts: { lg: [], md: [], sm: [], xs: [] },
  currentBreakpoint: 'lg',
}

// =============================================================================
// Helpers
// =============================================================================

function generateWidgetId(type: WidgetType): string {
  const timestamp = Date.now()
  const random = Math.random().toString(36).substring(2, 8)
  return `${type}-${timestamp}-${random}`
}

// Grid column counts per breakpoint
const BREAKPOINT_COLS: Record<Breakpoint, number> = {
  lg: 12,
  md: 10,
  sm: 6,
  xs: 4,
}

// =============================================================================
// Store
// =============================================================================

type DashboardStore = DashboardState & DashboardActions

export const useDashboardStore = create<DashboardStore>()(
  persist(
    immer((set, get) => ({
      // Initial state
      ...defaultState,
      isDragging: false,
      isResizing: false,
      history: { past: [], future: [] },

      // Actions
      addWidget: (type: WidgetType, config: Record<string, unknown> = {}) => {
        const definition = getWidgetDefinition(type)
        if (!definition) {
          console.warn(`Widget type "${type}" not registered`)
          return
        }

        const id = generateWidgetId(type)
        const now = Date.now()

        const widget: Widget = {
          id,
          type,
          config,
          createdAt: now,
          updatedAt: now,
        }

        set((state) => {
          // Save to history before changing
          state.history.past.push({
            layouts: JSON.parse(JSON.stringify(state.layouts)),
            widgets: JSON.parse(JSON.stringify(state.widgets)),
          })
          state.history.future = []

          // Add widget
          state.widgets[id] = widget

          // Add layout entry for each breakpoint
          const breakpoints: Breakpoint[] = ['lg', 'md', 'sm', 'xs']
          for (const bp of breakpoints) {
            const { w, h } = definition.defaultSize

            // Adjust size for breakpoint
            const adjustedSize = adjustSizeForBreakpoint(w, h, bp)

            // Find next available position using smart algorithm
            const existingLayouts = state.layouts[bp]
            const position = findNextAvailablePosition(
              existingLayouts,
              adjustedSize.w,
              adjustedSize.h,
              bp
            )

            const layout: WidgetLayout = {
              i: id,
              x: position.x,
              y: position.y,
              w: adjustedSize.w,
              h: adjustedSize.h,
              minW: definition.minSize?.w,
              minH: definition.minSize?.h,
              maxW: definition.maxSize?.w,
              maxH: definition.maxSize?.h,
            }

            state.layouts[bp].push(layout)
          }
        })
      },

      removeWidget: (id: string) => {
        set((state) => {
          if (!state.widgets[id]) return

          // Save to history
          state.history.past.push({
            layouts: JSON.parse(JSON.stringify(state.layouts)),
            widgets: JSON.parse(JSON.stringify(state.widgets)),
          })
          state.history.future = []

          // Remove widget
          delete state.widgets[id]

          // Remove from all breakpoint layouts
          const breakpoints: Breakpoint[] = ['lg', 'md', 'sm', 'xs']
          for (const bp of breakpoints) {
            state.layouts[bp] = state.layouts[bp].filter((l) => l.i !== id)
          }
        })
      },

      updateWidgetConfig: (
        id: string,
        config: Partial<Record<string, unknown>>
      ) => {
        set((state) => {
          const widget = state.widgets[id]
          if (!widget) return

          widget.config = { ...widget.config, ...config }
          widget.updatedAt = Date.now()
        })
      },

      updateLayouts: (breakpoint: Breakpoint, layout: WidgetLayout[]) => {
        set((state) => {
          state.layouts[breakpoint] = layout
        })
      },

      updateAllLayouts: (layouts: Partial<ResponsiveLayouts>) => {
        set((state) => {
          // Save to history
          state.history.past.push({
            layouts: JSON.parse(JSON.stringify(state.layouts)),
            widgets: JSON.parse(JSON.stringify(state.widgets)),
          })
          state.history.future = []

          // Update layouts
          Object.assign(state.layouts, layouts)
        })
      },

      setCurrentBreakpoint: (breakpoint: Breakpoint) => {
        set((state) => {
          state.currentBreakpoint = breakpoint
        })
      },

      setDragging: (isDragging: boolean) => {
        set((state) => {
          state.isDragging = isDragging
        })
      },

      setResizing: (isResizing: boolean) => {
        set((state) => {
          state.isResizing = isResizing
        })
      },

      undo: () => {
        set((state) => {
          const previous = state.history.past.pop()
          if (!previous) return

          // Save current to future
          state.history.future.push({
            layouts: JSON.parse(JSON.stringify(state.layouts)),
            widgets: JSON.parse(JSON.stringify(state.widgets)),
          })

          // Restore previous
          state.layouts = previous.layouts
          state.widgets = previous.widgets
        })
      },

      redo: () => {
        set((state) => {
          const next = state.history.future.pop()
          if (!next) return

          // Save current to past
          state.history.past.push({
            layouts: JSON.parse(JSON.stringify(state.layouts)),
            widgets: JSON.parse(JSON.stringify(state.widgets)),
          })

          // Restore next
          state.layouts = next.layouts
          state.widgets = next.widgets
        })
      },

      canUndo: () => {
        return get().history.past.length > 0
      },

      canRedo: () => {
        return get().history.future.length > 0
      },

      resetDashboard: () => {
        set((state) => {
          state.widgets = {}
          state.layouts = { lg: [], md: [], sm: [], xs: [] }
          state.currentBreakpoint = 'lg'
          state.history = { past: [], future: [] }
        })
      },
    })),
    {
      name: STORAGE_KEY,
      storage: createJSONStorage(() => localStorage),
      partialize: (state) => ({
        widgets: state.widgets,
        layouts: state.layouts,
        currentBreakpoint: state.currentBreakpoint,
      }),
    }
  )
)

// =============================================================================
// Selectors
// =============================================================================

export const selectWidgets = (state: DashboardStore) =>
  Object.values(state.widgets)
export const selectLayouts = (state: DashboardStore) => state.layouts
export const selectCurrentBreakpoint = (state: DashboardStore) =>
  state.currentBreakpoint
export const selectIsDragging = (state: DashboardStore) => state.isDragging
export const selectIsResizing = (state: DashboardStore) => state.isResizing
export const selectWidgetCount = (state: DashboardStore) =>
  Object.keys(state.widgets).length

import { describe, it, expect, beforeEach } from 'vitest'
import { useDashboardStore } from '@/stores/dashboard-store'

// Import widgets to register them
import '@/components/widgets'

describe('Dashboard Store', () => {
  beforeEach(() => {
    // Reset store before each test
    useDashboardStore.getState().resetDashboard()
  })

  it('should start with empty widgets', () => {
    const state = useDashboardStore.getState()
    expect(Object.keys(state.widgets)).toHaveLength(0)
  })

  it('should add a widget', () => {
    useDashboardStore.getState().addWidget('placeholder')

    const state = useDashboardStore.getState()
    const widgets = Object.values(state.widgets)

    expect(widgets).toHaveLength(1)
    expect(widgets[0].type).toBe('placeholder')
  })

  it('should add a clock widget', () => {
    useDashboardStore.getState().addWidget('clock')

    const state = useDashboardStore.getState()
    const widgets = Object.values(state.widgets)

    expect(widgets).toHaveLength(1)
    expect(widgets[0].type).toBe('clock')
  })

  it('should create layouts for all breakpoints when adding widget', () => {
    useDashboardStore.getState().addWidget('placeholder')

    const state = useDashboardStore.getState()

    expect(state.layouts.lg).toHaveLength(1)
    expect(state.layouts.md).toHaveLength(1)
    expect(state.layouts.sm).toHaveLength(1)
    expect(state.layouts.xs).toHaveLength(1)
  })

  it('should remove a widget', () => {
    useDashboardStore.getState().addWidget('placeholder')

    let state = useDashboardStore.getState()
    const widgetId = Object.keys(state.widgets)[0]

    useDashboardStore.getState().removeWidget(widgetId)

    state = useDashboardStore.getState()
    expect(Object.keys(state.widgets)).toHaveLength(0)
    expect(state.layouts.lg).toHaveLength(0)
  })

  it('should support undo/redo', () => {
    // Add widget
    useDashboardStore.getState().addWidget('placeholder')
    expect(Object.keys(useDashboardStore.getState().widgets)).toHaveLength(1)

    // Undo should remove it
    useDashboardStore.getState().undo()
    expect(Object.keys(useDashboardStore.getState().widgets)).toHaveLength(0)

    // Redo should restore it
    useDashboardStore.getState().redo()
    expect(Object.keys(useDashboardStore.getState().widgets)).toHaveLength(1)
  })

  it('should add multiple widgets with smart positioning', () => {
    useDashboardStore.getState().addWidget('placeholder')
    useDashboardStore.getState().addWidget('clock')
    useDashboardStore.getState().addWidget('placeholder')

    const state = useDashboardStore.getState()
    expect(Object.keys(state.widgets)).toHaveLength(3)

    // All widgets should have layouts
    expect(state.layouts.lg).toHaveLength(3)
  })
})

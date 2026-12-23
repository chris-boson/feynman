import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { Dashboard } from '@/components/dashboard/Dashboard'
import { useDashboardStore } from '@/stores/dashboard-store'

describe('Dashboard with widgets', () => {
  let container: HTMLDivElement
  let root: Root

  const removeClockButton = () =>
    container.querySelector('[aria-label="Remove Clock widget"]')

  beforeEach(() => {
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    vi.stubGlobal(
      'ResizeObserver',
      class {
        observe() {}
        unobserve() {}
        disconnect() {}
      }
    )
    localStorage.clear()
    useDashboardStore.getState().resetDashboard()
    container = document.createElement('div')
    document.body.appendChild(container)
    root = createRoot(container)
  })

  afterEach(async () => {
    await act(async () => root.unmount())
    container.remove()
    vi.unstubAllGlobals()
  })

  it('renders saved widgets', async () => {
    useDashboardStore.getState().addWidget('clock')
    await act(async () => root.render(<Dashboard />))

    await vi.waitFor(() => expect(removeClockButton()).not.toBeNull())
  })

  it('keeps rendering when a widget is added to an empty dashboard', async () => {
    await act(async () => root.render(<Dashboard />))
    await act(async () => useDashboardStore.getState().addWidget('clock'))

    await vi.waitFor(() => expect(removeClockButton()).not.toBeNull())
  })
})

import { act } from 'react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { SolarWidget } from '@/components/widgets/SolarWidget'
import type { Widget } from '@/lib/widget-types'

const openedUrls: string[] = []

class FakeEventSource {
  constructor(url: string) {
    openedUrls.push(url)
  }
  addEventListener() {}
  close() {}
}

function widgetWith(config: Record<string, unknown>): Widget {
  return { id: 'solar-1', type: 'solar', config, createdAt: 1, updatedAt: 1 }
}

describe('SolarWidget', () => {
  let container: HTMLDivElement
  let root: Root

  const renderWidget = (config: Record<string, unknown>) =>
    act(async () =>
      root.render(
        <SolarWidget
          widget={widgetWith(config)}
          isEditing={false}
          onConfigChange={() => {}}
        />
      )
    )

  const stubIntegrations = (integrations: unknown[]) =>
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => Response.json({ integrations }))
    )

  beforeEach(() => {
    openedUrls.length = 0
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
    vi.stubGlobal('EventSource', FakeEventSource)
    container = document.createElement('div')
    root = createRoot(container)
  })

  afterEach(async () => {
    await act(async () => root.unmount())
    vi.unstubAllGlobals()
  })

  it('uses the Kostal integration when none is configured', async () => {
    stubIntegrations([
      { id: 'a', adapterId: 'mock' },
      { id: 'b', adapterId: 'kostal' },
    ])
    await renderWidget({})

    await vi.waitFor(() =>
      expect(openedUrls).toEqual(['/api/integrations/events?integrationIds=b'])
    )
  })

  it('keeps an explicitly configured integration', async () => {
    stubIntegrations([{ id: 'b', adapterId: 'kostal' }])
    await renderWidget({ instanceId: 'c' })

    expect(openedUrls).toEqual(['/api/integrations/events?integrationIds=c'])
  })

  it('points to the integrations page when there is no inverter', async () => {
    stubIntegrations([])
    await renderWidget({})

    await vi.waitFor(() =>
      expect(container.querySelector('a[href="/integrations"]')).not.toBeNull()
    )
  })
})

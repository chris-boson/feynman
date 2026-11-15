import { describe, it, expect } from 'vitest'
import {
  getAllWidgets,
  getWidgetDefinition,
  getWidgetsByCategory,
  isWidgetRegistered,
  getWidgetCount,
} from '@/components/widgets'

describe('Widget Registry', () => {
  it('should have placeholder widget registered', () => {
    expect(isWidgetRegistered('placeholder')).toBe(true)
  })

  it('should have clock widget registered', () => {
    expect(isWidgetRegistered('clock')).toBe(true)
  })

  it('should return correct widget count', () => {
    expect(getWidgetCount()).toBe(3)
  })

  it('should get all registered widgets', () => {
    const widgets = getAllWidgets()
    expect(widgets).toHaveLength(3)

    const types = widgets.map((w) => w.type)
    expect(types).toContain('placeholder')
    expect(types).toContain('clock')
    expect(types).toContain('solar')
  })

  it('should get widget definition by type', () => {
    const clock = getWidgetDefinition('clock')

    expect(clock).toBeDefined()
    expect(clock?.name).toBe('Clock')
    expect(clock?.category).toBe('info')
    expect(clock?.defaultSize).toEqual({ w: 2, h: 2 })
  })

  it('should get widgets by category', () => {
    const infoWidgets = getWidgetsByCategory('info')

    expect(infoWidgets.length).toBeGreaterThan(0)
    expect(infoWidgets.every((w) => w.category === 'info')).toBe(true)
  })

  it('should return undefined for unregistered widget', () => {
    const unknown = getWidgetDefinition('nonexistent' as any)
    expect(unknown).toBeUndefined()
  })
})

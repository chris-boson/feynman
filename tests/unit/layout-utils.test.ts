import { describe, it, expect } from 'vitest'
import {
  findNextAvailablePosition,
  isGridFull,
  getColumnsForBreakpoint,
  adjustSizeForBreakpoint,
} from '@/lib/layout-utils'
import type { WidgetLayout } from '@/lib/widget-types'

describe('Layout Utils', () => {
  describe('findNextAvailablePosition', () => {
    it('should place first widget at origin', () => {
      const position = findNextAvailablePosition([], 2, 2, 'lg')
      expect(position).toEqual({ x: 0, y: 0 })
    })

    it('should place second widget next to first if space available', () => {
      const existing: WidgetLayout[] = [
        { i: 'w1', x: 0, y: 0, w: 2, h: 2 },
      ]
      const position = findNextAvailablePosition(existing, 2, 2, 'lg')
      expect(position.x).toBe(2)
      expect(position.y).toBe(0)
    })

    it('should place widget on new row if no horizontal space', () => {
      const existing: WidgetLayout[] = [
        { i: 'w1', x: 0, y: 0, w: 12, h: 2 },
      ]
      const position = findNextAvailablePosition(existing, 2, 2, 'lg')
      expect(position.x).toBe(0)
      expect(position.y).toBe(2)
    })
  })

  describe('getColumnsForBreakpoint', () => {
    it('should return 12 columns for lg', () => {
      expect(getColumnsForBreakpoint('lg')).toBe(12)
    })

    it('should return 10 columns for md', () => {
      expect(getColumnsForBreakpoint('md')).toBe(10)
    })

    it('should return 6 columns for sm', () => {
      expect(getColumnsForBreakpoint('sm')).toBe(6)
    })

    it('should return 4 columns for xs', () => {
      expect(getColumnsForBreakpoint('xs')).toBe(4)
    })
  })

  describe('adjustSizeForBreakpoint', () => {
    it('should not adjust size when it fits', () => {
      const result = adjustSizeForBreakpoint(3, 2, 'lg')
      expect(result).toEqual({ w: 3, h: 2 })
    })

    it('should clamp width to columns for small breakpoints', () => {
      const result = adjustSizeForBreakpoint(8, 2, 'xs')
      expect(result.w).toBe(4) // xs has 4 columns
      expect(result.h).toBe(2)
    })
  })

  describe('isGridFull', () => {
    it('should return false for empty grid', () => {
      expect(isGridFull([], 'lg')).toBe(false)
    })

    it('should return false for partially filled grid', () => {
      const layouts: WidgetLayout[] = [
        { i: 'w1', x: 0, y: 0, w: 2, h: 2 },
      ]
      expect(isGridFull(layouts, 'lg')).toBe(false)
    })
  })
})

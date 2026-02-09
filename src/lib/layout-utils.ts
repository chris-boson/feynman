import type { WidgetLayout, Breakpoint } from './widget-types'

// Grid column counts per breakpoint
const BREAKPOINT_COLS: Record<Breakpoint, number> = {
  lg: 12,
  md: 10,
  sm: 6,
  xs: 4,
}

interface GridCell {
  x: number
  y: number
}

/**
 * Find the next available position in the grid for a widget of given size.
 * Uses a simple algorithm: scan from top-left, row by row.
 */
export function findNextAvailablePosition(
  existingLayouts: WidgetLayout[],
  widgetWidth: number,
  widgetHeight: number,
  breakpoint: Breakpoint = 'lg'
): GridCell {
  const cols = BREAKPOINT_COLS[breakpoint]

  // If no existing widgets, place at origin
  if (existingLayouts.length === 0) {
    return { x: 0, y: 0 }
  }

  // Build occupancy grid
  const maxY = Math.max(...existingLayouts.map((l) => l.y + l.h), 0) + widgetHeight + 1
  const occupancy: boolean[][] = Array(maxY)
    .fill(null)
    .map(() => Array(cols).fill(false))

  // Mark occupied cells
  for (const layout of existingLayouts) {
    for (let dy = 0; dy < layout.h; dy++) {
      for (let dx = 0; dx < layout.w; dx++) {
        const cellY = layout.y + dy
        const cellX = layout.x + dx
        if (cellY < occupancy.length && cellX < cols) {
          occupancy[cellY][cellX] = true
        }
      }
    }
  }

  // Find first position where widget fits
  for (let y = 0; y < maxY; y++) {
    for (let x = 0; x <= cols - widgetWidth; x++) {
      if (canPlaceWidget(occupancy, x, y, widgetWidth, widgetHeight, cols)) {
        return { x, y }
      }
    }
  }

  // If no space found, place below all existing widgets
  const bottomY = Math.max(...existingLayouts.map((l) => l.y + l.h), 0)
  return { x: 0, y: bottomY }
}

function canPlaceWidget(
  occupancy: boolean[][],
  x: number,
  y: number,
  w: number,
  h: number,
  cols: number
): boolean {
  // Check bounds
  if (x + w > cols) return false

  // Check all cells the widget would occupy
  for (let dy = 0; dy < h; dy++) {
    for (let dx = 0; dx < w; dx++) {
      const cellY = y + dy
      const cellX = x + dx

      // If outside occupancy grid, it's free
      if (cellY >= occupancy.length) continue

      // If cell is occupied, can't place here
      if (occupancy[cellY][cellX]) return false
    }
  }

  return true
}

/**
 * Check if the grid is full (no space for a widget of minimum size 1x1).
 */
export function isGridFull(
  existingLayouts: WidgetLayout[],
  breakpoint: Breakpoint = 'lg',
  maxRows: number = 50
): boolean {
  const cols = BREAKPOINT_COLS[breakpoint]

  // Calculate total possible cells vs occupied cells
  const occupiedCells = existingLayouts.reduce((sum, l) => sum + l.w * l.h, 0)
  const maxCells = cols * maxRows

  // If we've exceeded reasonable bounds, consider it full
  if (occupiedCells >= maxCells * 0.9) {
    return true
  }

  // Try to find space for a 1x1 widget
  const position = findNextAvailablePosition(existingLayouts, 1, 1, breakpoint)
  return position.y >= maxRows
}

/**
 * Get the number of columns for a breakpoint.
 */
export function getColumnsForBreakpoint(breakpoint: Breakpoint): number {
  return BREAKPOINT_COLS[breakpoint]
}

/**
 * Adjust widget size to fit within breakpoint columns.
 */
export function adjustSizeForBreakpoint(
  width: number,
  height: number,
  breakpoint: Breakpoint
): { w: number; h: number } {
  const cols = BREAKPOINT_COLS[breakpoint]
  return {
    w: Math.min(width, cols),
    h: height,
  }
}

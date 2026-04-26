/**
 * Dashboard Widget System - TypeScript Interfaces
 *
 * These interfaces define the contracts for the widget system.
 * All components and hooks must conform to these types.
 */

// =============================================================================
// Core Widget Types
// =============================================================================

/**
 * Available widget types in the system.
 * Extend this union type when adding new widget types.
 */
export type WidgetType =
  | 'clock'
  | 'weather'
  | 'calendar'
  | 'notes'
  | 'todo'
  | 'placeholder'
  | 'solar'

/**
 * Widget category for catalog organization.
 */
export type WidgetCategory = 'energy' | 'environment' | 'controls' | 'info'

/**
 * Responsive breakpoint identifiers.
 */
export type Breakpoint = 'lg' | 'md' | 'sm' | 'xs'

// =============================================================================
// Widget Data Structures
// =============================================================================

/**
 * A widget instance placed on the dashboard.
 */
export interface Widget {
  /** Unique identifier for this widget instance */
  id: string
  /** Widget type (determines which component renders) */
  type: WidgetType
  /** Widget-specific configuration */
  config: Record<string, unknown>
  /** Creation timestamp (Unix ms) */
  createdAt: number
  /** Last update timestamp (Unix ms) */
  updatedAt: number
}

/**
 * Widget position and size within the grid.
 * Compatible with react-grid-layout's Layout type.
 */
export interface WidgetLayout {
  /** Widget ID (must match Widget.id) */
  i: string
  /** Column position (0-indexed from left) */
  x: number
  /** Row position (0-indexed from top) */
  y: number
  /** Width in grid columns */
  w: number
  /** Height in grid rows */
  h: number
  /** Minimum width constraint */
  minW?: number
  /** Minimum height constraint */
  minH?: number
  /** Maximum width constraint */
  maxW?: number
  /** Maximum height constraint */
  maxH?: number
  /** If true, widget cannot be moved or resized */
  static?: boolean
}

/**
 * Layout configurations for each responsive breakpoint.
 */
export interface ResponsiveLayouts {
  lg: WidgetLayout[]
  md: WidgetLayout[]
  sm: WidgetLayout[]
  xs: WidgetLayout[]
}

// =============================================================================
// Widget Registry Types
// =============================================================================

/**
 * Size specification for widgets.
 */
export interface WidgetSize {
  /** Width in grid columns */
  w: number
  /** Height in grid rows */
  h: number
}

/**
 * Props passed to widget content components.
 */
export interface WidgetProps {
  /** The widget instance data */
  widget: Widget
  /** Whether the dashboard is in edit mode */
  isEditing: boolean
  /** Callback to update widget configuration */
  onConfigChange: (config: Partial<Record<string, unknown>>) => void
}

/**
 * Widget definition for the registry.
 * Used by the widget catalog and for creating new widget instances.
 */
export interface WidgetDefinition {
  /** Unique widget type identifier */
  type: WidgetType
  /** Human-readable display name */
  name: string
  /** Brief description for catalog */
  description: string
  /** Icon component for catalog display */
  icon: React.ComponentType<{ className?: string }>
  /** Widget content component */
  component: React.ComponentType<WidgetProps>
  /** Default size when widget is added */
  defaultSize: WidgetSize
  /** Minimum allowed size */
  minSize?: WidgetSize
  /** Maximum allowed size */
  maxSize?: WidgetSize
  /** Category for catalog grouping */
  category: WidgetCategory
}

// =============================================================================
// Store Types
// =============================================================================

/**
 * Complete dashboard state structure.
 */
export interface DashboardState {
  /** All widgets by ID */
  widgets: Record<string, Widget>
  /** Layouts per breakpoint */
  layouts: ResponsiveLayouts
  /** Currently active breakpoint */
  currentBreakpoint: Breakpoint
  /** Whether a widget is being dragged */
  isDragging: boolean
  /** Whether a widget is being resized */
  isResizing: boolean
  /** Undo/redo history */
  history: {
    past: Array<{ layouts: ResponsiveLayouts; widgets: Record<string, Widget> }>
    future: Array<{ layouts: ResponsiveLayouts; widgets: Record<string, Widget> }>
  }
}

/**
 * Dashboard store actions.
 */
export interface DashboardActions {
  /** Add a new widget to the dashboard */
  addWidget: (type: WidgetType, config?: Record<string, unknown>) => void
  /** Remove a widget from the dashboard */
  removeWidget: (id: string) => void
  /** Update a widget's configuration */
  updateWidgetConfig: (
    id: string,
    config: Partial<Record<string, unknown>>
  ) => void
  /** Update layout for a specific breakpoint */
  updateLayouts: (breakpoint: Breakpoint, layout: WidgetLayout[]) => void
  /** Update layouts for all breakpoints */
  updateAllLayouts: (layouts: Partial<ResponsiveLayouts>) => void
  /** Set the current responsive breakpoint */
  setCurrentBreakpoint: (breakpoint: Breakpoint) => void
  /** Set dragging state */
  setDragging: (isDragging: boolean) => void
  /** Set resizing state */
  setResizing: (isResizing: boolean) => void
  /** Undo last action */
  undo: () => void
  /** Redo last undone action */
  redo: () => void
  /** Check if undo is available */
  canUndo: () => boolean
  /** Check if redo is available */
  canRedo: () => boolean
  /** Reset dashboard to default state */
  resetDashboard: () => void
}

// =============================================================================
// Component Props
// =============================================================================

/**
 * Props for the main Dashboard component.
 */
export interface DashboardProps {
  /** Whether edit mode is enabled */
  isEditing?: boolean
  /** Callback when edit mode changes */
  onEditModeChange?: (isEditing: boolean) => void
}

/**
 * Props for the DashboardGrid component.
 */
export interface DashboardGridProps {
  /** Widget definitions for rendering */
  widgets: Widget[]
  /** Current layouts */
  layouts: ResponsiveLayouts
  /** Callback when layout changes */
  onLayoutChange: (
    layout: WidgetLayout[],
    allLayouts: ResponsiveLayouts
  ) => void
  /** Callback when breakpoint changes */
  onBreakpointChange: (breakpoint: Breakpoint) => void
  /** Whether widgets can be moved/resized */
  isEditable: boolean
}

/**
 * Props for the WidgetFrame component.
 */
export interface WidgetFrameProps {
  /** Widget instance */
  widget: Widget
  /** Widget definition from registry */
  definition: WidgetDefinition
  /** Whether the dashboard is in edit mode */
  isEditing: boolean
  /** Callback to remove this widget */
  onRemove: () => void
  /** Callback to update widget config */
  onConfigChange: (config: Partial<Record<string, unknown>>) => void
  /** Child content */
  children: React.ReactNode
}

/**
 * Props for the WidgetCatalog component.
 */
export interface WidgetCatalogProps {
  /** Whether the catalog is open */
  isOpen: boolean
  /** Callback to close the catalog */
  onClose: () => void
  /** Callback when a widget is selected */
  onSelectWidget: (type: WidgetType) => void
}

/**
 * Props for the EmptyState component.
 */
export interface EmptyStateProps {
  /** Callback to open the widget catalog */
  onAddWidget: () => void
}

// =============================================================================
// Storage Types
// =============================================================================

/**
 * Persisted dashboard data structure.
 */
export interface PersistedDashboardData {
  widgets: Record<string, Widget>
  layouts: ResponsiveLayouts
  currentBreakpoint: Breakpoint
  version: number
  lastModified: number
}

/**
 * Storage API interface (for future server migration).
 */
export interface DashboardStorageAPI {
  /** Load dashboard data */
  load: () => Promise<PersistedDashboardData | null>
  /** Save dashboard data */
  save: (
    data: Omit<PersistedDashboardData, 'version' | 'lastModified'>
  ) => Promise<boolean>
  /** Clear all data */
  clear: () => Promise<void>
  /** Export data as JSON string */
  export: () => Promise<string>
  /** Import data from JSON string */
  import: (json: string) => Promise<boolean>
}

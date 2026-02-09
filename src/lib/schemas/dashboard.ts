import { z } from 'zod'

// =============================================================================
// Enumeration Schemas
// =============================================================================

export const WidgetTypeSchema = z.enum([
  'clock',
  'weather',
  'calendar',
  'notes',
  'todo',
  'placeholder',
])

export const WidgetCategorySchema = z.enum([
  'energy',
  'environment',
  'controls',
  'info',
])

export const BreakpointSchema = z.enum(['lg', 'md', 'sm', 'xs'])

// =============================================================================
// Data Structure Schemas
// =============================================================================

export const WidgetSchema = z.object({
  id: z.string().min(1),
  type: WidgetTypeSchema,
  config: z.record(z.string(), z.unknown()).default({}),
  createdAt: z.number().positive(),
  updatedAt: z.number().positive(),
})

export const WidgetLayoutSchema = z.object({
  i: z.string().min(1),
  x: z.number().int().min(0),
  y: z.number().int().min(0),
  w: z.number().int().min(1),
  h: z.number().int().min(1),
  minW: z.number().int().min(1).optional(),
  minH: z.number().int().min(1).optional(),
  maxW: z.number().int().min(1).optional(),
  maxH: z.number().int().min(1).optional(),
  static: z.boolean().optional(),
})

export const ResponsiveLayoutsSchema = z.object({
  lg: z.array(WidgetLayoutSchema),
  md: z.array(WidgetLayoutSchema),
  sm: z.array(WidgetLayoutSchema),
  xs: z.array(WidgetLayoutSchema),
})

export const WidgetSizeSchema = z.object({
  w: z.number().int().min(1),
  h: z.number().int().min(1),
})

// =============================================================================
// State Schemas
// =============================================================================

export const HistorySnapshotSchema = z.object({
  layouts: ResponsiveLayoutsSchema,
  widgets: z.record(z.string(), WidgetSchema),
})

export const DashboardStateSchema = z.object({
  widgets: z.record(z.string(), WidgetSchema),
  layouts: ResponsiveLayoutsSchema,
  currentBreakpoint: BreakpointSchema,
  version: z.number().int().positive(),
  lastModified: z.number().positive(),
})

// =============================================================================
// Persisted Data Schema
// =============================================================================

export const PersistedDashboardDataSchema = z.object({
  widgets: z.record(z.string(), WidgetSchema),
  layouts: ResponsiveLayoutsSchema,
  currentBreakpoint: BreakpointSchema,
  version: z.number().int().positive(),
  lastModified: z.number().positive(),
})

// =============================================================================
// Type Exports (inferred from schemas)
// =============================================================================

export type WidgetTypeEnum = z.infer<typeof WidgetTypeSchema>
export type WidgetCategoryEnum = z.infer<typeof WidgetCategorySchema>
export type BreakpointEnum = z.infer<typeof BreakpointSchema>
export type WidgetData = z.infer<typeof WidgetSchema>
export type WidgetLayoutData = z.infer<typeof WidgetLayoutSchema>
export type ResponsiveLayoutsData = z.infer<typeof ResponsiveLayoutsSchema>
export type DashboardStateData = z.infer<typeof DashboardStateSchema>
export type PersistedDashboardDataType = z.infer<
  typeof PersistedDashboardDataSchema
>

// =============================================================================
// Validation Helpers
// =============================================================================

/**
 * Validate persisted data from localStorage
 */
export function validatePersistedData(
  data: unknown
): PersistedDashboardDataType | null {
  const result = PersistedDashboardDataSchema.safeParse(data)
  if (result.success) {
    return result.data
  }
  console.warn('Invalid persisted dashboard data:', result.error.issues)
  return null
}

/**
 * Validate a single widget
 */
export function validateWidget(data: unknown): WidgetData | null {
  const result = WidgetSchema.safeParse(data)
  if (result.success) {
    return result.data
  }
  return null
}

/**
 * Validate layout data
 */
export function validateLayout(data: unknown): WidgetLayoutData | null {
  const result = WidgetLayoutSchema.safeParse(data)
  if (result.success) {
    return result.data
  }
  return null
}

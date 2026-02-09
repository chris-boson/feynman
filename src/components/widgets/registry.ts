import type { WidgetDefinition, WidgetType } from '@/lib/widget-types'

// =============================================================================
// Widget Registry
// =============================================================================

const widgetRegistry = new Map<WidgetType, WidgetDefinition>()

/**
 * Register a widget type with the registry.
 * Must be called before the widget can be used in the dashboard.
 */
export function registerWidget(definition: WidgetDefinition): void {
  if (widgetRegistry.has(definition.type)) {
    console.warn(
      `Widget type "${definition.type}" is already registered. Overwriting.`
    )
  }
  widgetRegistry.set(definition.type, definition)
}

/**
 * Get a widget definition by type.
 */
export function getWidgetDefinition(
  type: WidgetType
): WidgetDefinition | undefined {
  return widgetRegistry.get(type)
}

/**
 * Get all registered widget definitions.
 */
export function getAllWidgets(): WidgetDefinition[] {
  return Array.from(widgetRegistry.values())
}

/**
 * Get widgets filtered by category.
 */
export function getWidgetsByCategory(
  category: WidgetDefinition['category']
): WidgetDefinition[] {
  return getAllWidgets().filter((w) => w.category === category)
}

/**
 * Check if a widget type is registered.
 */
export function isWidgetRegistered(type: WidgetType): boolean {
  return widgetRegistry.has(type)
}

/**
 * Get the count of registered widgets.
 */
export function getWidgetCount(): number {
  return widgetRegistry.size
}

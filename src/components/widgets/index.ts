/**
 * Widget registration module.
 * Import this file to ensure all widgets are registered with the registry.
 */

import { registerWidget } from './registry'
import { PlaceholderWidget, PlaceholderIcon } from './PlaceholderWidget'
import { ClockWidget, ClockIcon } from './ClockWidget'
import { SolarWidget, SolarIcon } from './SolarWidget'

// Register placeholder widget
registerWidget({
  type: 'placeholder',
  name: 'Placeholder',
  description: 'A placeholder widget for testing',
  icon: PlaceholderIcon,
  component: PlaceholderWidget,
  defaultSize: { w: 2, h: 2 },
  minSize: { w: 1, h: 1 },
  maxSize: { w: 12, h: 12 },
  category: 'info',
})

// Register clock widget
registerWidget({
  type: 'clock',
  name: 'Clock',
  description: 'Display current time and date',
  icon: ClockIcon,
  component: ClockWidget,
  defaultSize: { w: 2, h: 2 },
  minSize: { w: 2, h: 2 },
  maxSize: { w: 4, h: 4 },
  category: 'info',
})

// Register solar widget
registerWidget({
  type: 'solar',
  name: 'Solar Overview',
  description: 'Live solar production, home consumption, grid, and battery from a Kostal integration',
  icon: SolarIcon,
  component: SolarWidget,
  defaultSize: { w: 2, h: 3 },
  minSize: { w: 2, h: 2 },
  maxSize: { w: 4, h: 6 },
  category: 'energy',
})

// Re-export registry functions
export {
  registerWidget,
  getWidgetDefinition,
  getAllWidgets,
  getWidgetsByCategory,
  isWidgetRegistered,
  getWidgetCount,
} from './registry'

// Re-export widget components
export { PlaceholderWidget, PlaceholderIcon } from './PlaceholderWidget'
export { ClockWidget, ClockIcon } from './ClockWidget'
export { SolarWidget, SolarIcon } from './SolarWidget'
export { WidgetCard } from './WidgetCard'
export { WidgetCatalog } from './WidgetCatalog'

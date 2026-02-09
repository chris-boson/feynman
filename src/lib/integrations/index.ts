// T057: Export all public APIs

// Core types
export type {
  AdapterCapabilities,
  AdapterCategory,
  CommandResult,
  ConfigField,
  ConfigurationSchema,
  ConnectionStatus,
  EventType,
  FieldType,
  IntegrationAdapter,
  IntegrationCommand,
  IntegrationEvent,
  IntegrationInstance,
  IntegrationState,
  ValidationRule,
} from './types'

// Values and classes from types
export {
  createIntegrationSchema,
  commandRequestSchema,
  ErrorCode,
  IntegrationError,
  updateIntegrationSchema,
} from './types'

// Base adapter class
export { BaseAdapter } from './adapters/base'

// Registry for adapter registration
export { AdapterRegistry } from './registry'

// Manager for integration lifecycle
export { IntegrationManager } from './manager'

// Event bus for real-time updates
export { IntegrationEventBus } from './events'

// Storage for configuration persistence
export { IntegrationStorage } from './storage'

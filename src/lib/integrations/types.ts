import { z } from 'zod'

// T005: Core type definitions

/**
 * Classification for adapter categories
 */
export type AdapterCategory =
  | 'solar'
  | 'heating'
  | 'air-quality'
  | 'blinds'
  | 'vehicle'
  | 'other'

/**
 * What operations an adapter supports
 */
export interface AdapterCapabilities {
  canFetchState: boolean
  canSendCommands: boolean
  canSubscribe: boolean
  pollInterval: number | null
}

/**
 * Connection state for an integration instance
 */
export type ConnectionStatus =
  | 'disconnected'
  | 'connecting'
  | 'connected'
  | 'error'

/**
 * Configuration field type for dynamic form generation
 */
export type FieldType =
  | 'string'
  | 'number'
  | 'boolean'
  | 'url'
  | 'email'
  | 'select'

// T009: ConfigurationSchema and ConfigField types

/**
 * Validation rule for configuration fields
 */
export interface ValidationRule {
  rule: 'min' | 'max' | 'pattern' | 'options'
  value: unknown
  message: string
}

/**
 * Definition of a single configuration field
 */
export interface ConfigField {
  name: string
  type: FieldType
  label: string
  description?: string
  required?: boolean
  sensitive?: boolean
  default?: unknown
  validation?: ValidationRule[]
}

/**
 * Schema defining what configuration an adapter requires
 */
export interface ConfigurationSchema {
  fields: ConfigField[]
}

/**
 * Registered adapter definition
 */
export interface IntegrationAdapter {
  id: string
  name: string
  description?: string
  category: AdapterCategory
  configSchema: ConfigurationSchema
  capabilities: AdapterCapabilities
}

/**
 * Configured integration instance
 */
export interface IntegrationInstance {
  id: string
  adapterId: string
  displayName: string
  config: Record<string, unknown>
  status: ConnectionStatus
  lastConnected: Date | null
  lastError: IntegrationError | null
  currentState?: IntegrationState
  createdAt: Date
  updatedAt: Date
}

// T006: IntegrationError class with ErrorCode enum

/**
 * Machine-readable error codes
 */
export enum ErrorCode {
  ADAPTER_NOT_FOUND = 'ADAPTER_NOT_FOUND',
  INSTANCE_NOT_FOUND = 'INSTANCE_NOT_FOUND',
  INVALID_CONFIG = 'INVALID_CONFIG',
  CONNECTION_FAILED = 'CONNECTION_FAILED',
  CONNECTION_TIMEOUT = 'CONNECTION_TIMEOUT',
  UNAUTHORIZED = 'UNAUTHORIZED',
  NETWORK_ERROR = 'NETWORK_ERROR',
  COMMAND_FAILED = 'COMMAND_FAILED',
  COMMAND_TIMEOUT = 'COMMAND_TIMEOUT',
  INTERNAL_ERROR = 'INTERNAL_ERROR',
}

/**
 * Structured error for integration failures
 */
export class IntegrationError extends Error {
  readonly code: ErrorCode
  readonly details?: Record<string, unknown>
  readonly recoverable: boolean
  readonly timestamp: Date

  constructor(
    code: ErrorCode,
    message: string,
    options?: {
      details?: Record<string, unknown>
      recoverable?: boolean
      cause?: unknown
    }
  ) {
    super(message, { cause: options?.cause })
    this.name = 'IntegrationError'
    this.code = code
    this.details = options?.details
    this.recoverable = options?.recoverable ?? false
    this.timestamp = new Date()
  }

  toJSON(): Record<string, unknown> {
    return {
      code: this.code,
      message: this.message,
      details: this.details,
      recoverable: this.recoverable,
      timestamp: this.timestamp.toISOString(),
    }
  }
}

// T007: IntegrationEvent and EventType types

/**
 * Classification of integration events
 */
export type EventType = 'state_update' | 'connection_changed' | 'error'

/**
 * Base state fields all adapters must provide
 */
export interface IntegrationState {
  online: boolean
  lastUpdated: Date
  [key: string]: unknown
}

/**
 * Event emitted by an integration
 */
export interface IntegrationEvent {
  id: string
  instanceId: string
  type: EventType
  payload: IntegrationState | ConnectionStatus | IntegrationError
  timestamp: Date
}

// T008: IntegrationCommand and CommandResult types

/**
 * Command to send to an integration
 */
export interface IntegrationCommand {
  id: string
  instanceId: string
  action: string
  parameters?: Record<string, unknown>
  sentAt: Date
}

/**
 * Result of executing a command
 */
export interface CommandResult {
  commandId: string
  success: boolean
  response?: unknown
  error?: IntegrationError | null
  completedAt: Date
}

// Zod schemas for API validation

export const createIntegrationSchema = z.object({
  adapterId: z.string().min(1),
  displayName: z.string().min(1).max(50),
  config: z.record(z.unknown()),
})

export const updateIntegrationSchema = z.object({
  displayName: z.string().min(1).max(50).optional(),
  config: z.record(z.unknown()).optional(),
})

export const commandRequestSchema = z.object({
  action: z.string().min(1),
  parameters: z.record(z.unknown()).optional(),
})

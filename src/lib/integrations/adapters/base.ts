import type { z, ZodObject, ZodRawShape } from 'zod'
import {
  AdapterCapabilities,
  AdapterCategory,
  CommandResult,
  ConfigurationSchema,
  ErrorCode,
  IntegrationCommand,
  IntegrationError,
  IntegrationState,
} from '../types'

/**
 * Abstract base class for integration adapters.
 *
 * Provides shared utilities and enforces the adapter contract.
 * All adapter implementations must extend this class.
 */
export abstract class BaseAdapter<TConfig = unknown> {
  /** Unique identifier for the adapter (lowercase, alphanumeric + hyphens) */
  abstract readonly id: string

  /** Human-readable display name */
  abstract readonly name: string

  /** Brief description of the adapter */
  abstract readonly description?: string

  /** Classification category */
  abstract readonly category: AdapterCategory

  /** Zod schema for configuration validation */
  abstract readonly configSchema: ZodObject<ZodRawShape>

  /** What operations this adapter supports */
  abstract readonly capabilities: AdapterCapabilities

  /** Current validated configuration (set after connect) */
  protected config: TConfig | null = null

  /**
   * Set by the manager before connect(). Adapters that poll on their own timer push each new state here,
   * including the first one fetched inside connect().
   */
  onStateUpdate: ((state: IntegrationState) => void) | null = null

  /**
   * Connect to the external system with validated configuration.
   * @throws IntegrationError on connection failure
   */
  abstract connect(config: TConfig): Promise<void>

  /**
   * Disconnect from the external system.
   * Should clean up any resources and reset state.
   */
  abstract disconnect(): Promise<void>

  /**
   * Fetch current state from the external system.
   * @throws IntegrationError if not connected or fetch fails
   */
  abstract fetchState(): Promise<IntegrationState>

  /**
   * Send a command to the external system.
   * Only implement if capabilities.canSendCommands is true.
   * @throws IntegrationError if adapter doesn't support commands
   */
  sendCommand?(command: IntegrationCommand): Promise<CommandResult>

  /**
   * Subscribe to real-time updates from the external system.
   * Only implement if capabilities.canSubscribe is true.
   * @returns Unsubscribe function to stop receiving updates
   */
  subscribe?(
    callback: (state: IntegrationState) => void
  ): Promise<() => void>

  /**
   * Get a human-readable configuration schema for UI rendering.
   * Converts the Zod schema to ConfigurationSchema format.
   */
  getConfigurationSchema(): ConfigurationSchema {
    const shape = this.configSchema.shape
    const fields = Object.entries(shape).map(([name, zodField]) => {
      const field = zodField as z.ZodTypeAny
      const description = field.description

      return {
        name,
        type: this.inferFieldType(field),
        label: this.formatLabel(name),
        description,
        required: !field.isOptional(),
        sensitive: name.toLowerCase().includes('password') ||
          name.toLowerCase().includes('apikey') ||
          name.toLowerCase().includes('secret') ||
          name.toLowerCase().includes('token'),
      }
    })

    return { fields }
  }

  /**
   * Validate configuration against the adapter's schema.
   * @throws IntegrationError if validation fails
   */
  validateConfig(config: unknown): TConfig {
    const result = this.configSchema.safeParse(config)
    if (!result.success) {
      const issues = result.error.issues.map((i) => i.message).join(', ')
      throw new IntegrationError(
        ErrorCode.INVALID_CONFIG,
        `Configuration validation failed: ${issues}`,
        { details: { issues: result.error.issues }, recoverable: true }
      )
    }
    return result.data as TConfig
  }

  /**
   * Log a message with adapter context.
   * Filters out sensitive data before logging.
   */
  protected log(
    level: 'debug' | 'info' | 'warn' | 'error',
    message: string,
    data?: Record<string, unknown>
  ): void {
    const sanitizedData = data ? this.sanitizeForLogging(data) : undefined
    const logFn = console[level] || console.log
    logFn(`[${this.id}] ${message}`, sanitizedData ?? '')
  }

  /**
   * Wrap any error into an IntegrationError.
   * Sanitizes the error message to remove sensitive data.
   */
  protected wrapError(
    error: unknown,
    code: ErrorCode = ErrorCode.INTERNAL_ERROR
  ): IntegrationError {
    if (error instanceof IntegrationError) {
      return error
    }

    const message =
      error instanceof Error
        ? this.sanitizeMessage(error.message)
        : 'An unexpected error occurred'

    return new IntegrationError(code, message, {
      recoverable: code !== ErrorCode.INVALID_CONFIG,
      cause: error,
    })
  }

  /**
   * Remove sensitive information from data before logging.
   */
  private sanitizeForLogging(
    data: Record<string, unknown>
  ): Record<string, unknown> {
    const sensitiveKeys = ['password', 'apikey', 'secret', 'token', 'key', 'credential']
    const sanitized: Record<string, unknown> = {}

    for (const [key, value] of Object.entries(data)) {
      const isSensitive = sensitiveKeys.some((s) =>
        key.toLowerCase().includes(s)
      )
      sanitized[key] = isSensitive ? '[REDACTED]' : value
    }

    return sanitized
  }

  /**
   * Remove potentially sensitive information from error messages.
   */
  private sanitizeMessage(message: string): string {
    // Remove IP addresses
    let sanitized = message.replace(
      /\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b/g,
      '[IP_REDACTED]'
    )
    // Remove URLs with credentials
    sanitized = sanitized.replace(
      /https?:\/\/[^:]+:[^@]+@/g,
      'https://[CREDENTIALS_REDACTED]@'
    )
    return sanitized
  }

  /**
   * Infer field type from Zod schema for UI rendering.
   */
  private inferFieldType(
    field: z.ZodTypeAny
  ): 'string' | 'number' | 'boolean' | 'url' | 'email' | 'select' {
    // Unwrap ZodOptional and ZodDefault to reach the inner type
    let inner = field
    while (
      inner._def?.typeName === 'ZodOptional' ||
      inner._def?.typeName === 'ZodDefault'
    ) {
      inner = inner._def.innerType
    }
    const typeName = inner._def?.typeName

    if (typeName === 'ZodNumber') return 'number'
    if (typeName === 'ZodBoolean') return 'boolean'
    if (typeName === 'ZodEnum') return 'select'

    // Check for URL or email refinements in string types
    if (typeName === 'ZodString') {
      const checks = (inner as z.ZodString)._def?.checks ?? []
      for (const check of checks) {
        if (check.kind === 'url') return 'url'
        if (check.kind === 'email') return 'email'
      }
    }

    return 'string'
  }

  /**
   * Convert camelCase or snake_case to human-readable label.
   */
  private formatLabel(name: string): string {
    return name
      .replace(/([A-Z])/g, ' $1')
      .replace(/_/g, ' ')
      .replace(/^\s/, '')
      .split(' ')
      .map((word) => word.charAt(0).toUpperCase() + word.slice(1).toLowerCase())
      .join(' ')
  }
}

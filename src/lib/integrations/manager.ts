import { BaseAdapter } from './adapters/base'
import { IntegrationEventBus } from './events'
import { AdapterRegistry } from './registry'
import { IntegrationStorage } from './storage'
import {
  CommandResult,
  ConnectionStatus,
  ErrorCode,
  IntegrationCommand,
  IntegrationError,
  IntegrationInstance,
  IntegrationState,
} from './types'
import { globalSingleton } from './singleton'

/**
 * Manages integration instances and their connection lifecycle.
 *
 * Responsible for creating, connecting, disconnecting, and
 * sending commands to integration instances.
 */
class IntegrationManagerClass {
  private instances = new Map<string, IntegrationInstance>()
  private adapters = new Map<string, BaseAdapter>()
  private fullConfigs = new Map<string, Record<string, unknown>>()
  private connectionCallbacks = new Map<string, (status: ConnectionStatus) => void>()
  private stateCallbacks = new Map<string, (state: IntegrationState) => void>()
  private reconnectAttempts = new Map<string, number>()
  private initialized = false

  /**
   * Create a new integration instance.
   * @throws IntegrationError if adapter not found or config invalid
   */
  createInstance(
    adapterId: string,
    displayName: string,
    config: Record<string, unknown>
  ): IntegrationInstance {
    // T020: Validate config against adapter's Zod schema
    const adapter = AdapterRegistry.getOrThrow(adapterId)
    const validatedConfig = adapter.validateConfig(config)

    const id = this.generateUUID()
    const now = new Date()

    const instance: IntegrationInstance = {
      id,
      adapterId,
      displayName,
      config: this.sanitizeConfigForClient(config, adapter),
      status: 'disconnected',
      lastConnected: null,
      lastError: null,
      createdAt: now,
      updatedAt: now,
    }

    // Store validated config internally (not exposed to client)
    this.instances.set(id, instance)

    // Clone the adapter for this instance (each instance gets its own adapter state)
    const AdapterClass = adapter.constructor as new () => BaseAdapter
    const instanceAdapter = new AdapterClass()
    this.adapters.set(id, instanceAdapter)

    // Store the validated config for connection
    ;(instanceAdapter as BaseAdapter & { _validatedConfig?: unknown })._validatedConfig = validatedConfig

    // T050: Store full config and persist to storage
    this.fullConfigs.set(id, config)
    this.persistInstance(id)

    return { ...instance }
  }

  /**
   * Connect to an integration.
   * @throws IntegrationError if already connected or connection fails
   */
  async connect(id: string): Promise<IntegrationInstance> {
    const instance = this.getInstanceOrThrow(id)
    const adapter = this.getAdapterForInstance(id)

    // T021: State transition - check current state
    if (instance.status === 'connected') {
      throw new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        'Integration is already connected',
        { recoverable: false }
      )
    }

    if (instance.status === 'connecting') {
      throw new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        'Connection already in progress',
        { recoverable: false }
      )
    }

    // T021: State transition - disconnected → connecting
    this.updateInstanceStatus(id, 'connecting')
    this.notifyConnectionChange(id, 'connecting')

    try {
      const validatedConfig = (adapter as BaseAdapter & { _validatedConfig?: unknown })._validatedConfig
      adapter.onStateUpdate = (state) => {
        const stored = this.instances.get(id)
        if (stored) stored.currentState = state
        this.notifyStateChange(id, state)
      }
      await adapter.connect(validatedConfig)

      // T021: State transition - connecting → connected
      this.updateInstanceStatus(id, 'connected')
      instance.lastConnected = new Date()
      instance.lastError = null
      this.notifyConnectionChange(id, 'connected')
      // Stores wasConnected=true so the integration is restored at the next server start.
      this.persistInstance(id)

      return this.getInstanceOrThrow(id)
    } catch (error) {
      // T021: State transition - connecting → error
      // T022: Sanitize error message
      const integrationError = this.sanitizeError(error)
      this.updateInstanceStatus(id, 'error', integrationError)
      this.notifyConnectionChange(id, 'error')

      throw integrationError
    }
  }

  /**
   * Disconnect from an integration.
   */
  async disconnect(id: string): Promise<IntegrationInstance> {
    const instance = this.getInstanceOrThrow(id)
    const adapter = this.getAdapterForInstance(id)

    if (instance.status === 'disconnected') {
      return { ...instance }
    }

    try {
      await adapter.disconnect()
    } catch (error) {
      // Log but don't fail - we want to mark as disconnected regardless
      console.warn(`Error during disconnect for ${id}:`, error)
    }

    // T021: State transition → disconnected
    this.updateInstanceStatus(id, 'disconnected')
    this.notifyConnectionChange(id, 'disconnected')
    // Persisting after an explicit disconnect stores wasConnected=false, so startup won't reconnect it.
    this.persistInstance(id)

    return this.getInstanceOrThrow(id)
  }

  /**
   * Get an integration instance by ID.
   */
  getInstance(id: string): IntegrationInstance | undefined {
    const instance = this.instances.get(id)
    return instance ? { ...instance } : undefined
  }

  /**
   * Get an integration instance by ID, throwing if not found.
   * @throws IntegrationError if instance doesn't exist
   */
  getInstanceOrThrow(id: string): IntegrationInstance {
    const instance = this.instances.get(id)
    if (!instance) {
      throw new IntegrationError(
        ErrorCode.INSTANCE_NOT_FOUND,
        `Integration instance "${id}" not found`,
        { details: { instanceId: id }, recoverable: false }
      )
    }
    return { ...instance }
  }

  /**
   * List all integration instances.
   */
  /** For read methods beyond fetchState (e.g. the inverter's history log). */
  getConnectedAdapter<T extends BaseAdapter = BaseAdapter>(adapterId: string): T | null {
    for (const [id, instance] of Array.from(this.instances.entries())) {
      if (instance.adapterId === adapterId && instance.status === 'connected') {
        return (this.adapters.get(id) as T | undefined) ?? null
      }
    }
    return null
  }

  listInstances(): IntegrationInstance[] {
    return Array.from(this.instances.values()).map((i) => ({ ...i }))
  }

  /**
   * Update an integration instance.
   * @throws IntegrationError if instance not found or validation fails
   */
  updateInstance(
    id: string,
    updates: { displayName?: string; config?: Record<string, unknown> }
  ): IntegrationInstance {
    const instance = this.getInstanceOrThrow(id)
    const adapter = this.getAdapterForInstance(id)

    if (updates.config) {
      // Validate new config
      const validatedConfig = adapter.validateConfig(updates.config)
      ;(adapter as BaseAdapter & { _validatedConfig?: unknown })._validatedConfig = validatedConfig
      instance.config = this.sanitizeConfigForClient(updates.config, adapter)
      // T050: Update stored full config
      this.fullConfigs.set(id, updates.config)
    }

    if (updates.displayName) {
      instance.displayName = updates.displayName
    }

    instance.updatedAt = new Date()
    this.instances.set(id, instance)

    // T050: Persist updated config
    this.persistInstance(id)

    return { ...instance }
  }

  /**
   * Delete an integration instance.
   */
  async deleteInstance(id: string): Promise<void> {
    const instance = this.instances.get(id)
    if (!instance) {
      return // Idempotent - no error if already deleted
    }

    // Disconnect if connected
    if (instance.status === 'connected' || instance.status === 'connecting') {
      await this.disconnect(id)
    }

    this.instances.delete(id)
    this.adapters.delete(id)
    this.fullConfigs.delete(id)
    this.connectionCallbacks.delete(id)
    this.stateCallbacks.delete(id)
    this.reconnectAttempts.delete(id)

    // T050: Delete from persistent storage
    IntegrationStorage.delete(id)
  }

  /**
   * Fetch current state from an integration.
   * @throws IntegrationError if not connected
   */
  async fetchState(id: string): Promise<IntegrationState> {
    const instance = this.getInstanceOrThrow(id)
    const adapter = this.getAdapterForInstance(id)

    if (instance.status !== 'connected') {
      throw new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        'Integration is not connected',
        { recoverable: true }
      )
    }

    const state = await adapter.fetchState()

    // Update cached state
    const storedInstance = this.instances.get(id)
    if (storedInstance) {
      storedInstance.currentState = state
      this.instances.set(id, storedInstance)
    }

    return state
  }

  /**
   * Register a callback for connection status changes.
   */
  onConnectionChange(
    id: string,
    callback: (status: ConnectionStatus) => void
  ): () => void {
    this.connectionCallbacks.set(id, callback)
    return () => this.connectionCallbacks.delete(id)
  }

  /**
   * Register a callback for state updates.
   */
  onStateChange(
    id: string,
    callback: (state: IntegrationState) => void
  ): () => void {
    this.stateCallbacks.set(id, callback)
    return () => this.stateCallbacks.delete(id)
  }

  /**
   * Send a command to an integration.
   * @throws IntegrationError if not connected or adapter doesn't support commands
   */
  async sendCommand(
    id: string,
    action: string,
    parameters?: Record<string, unknown>,
    timeoutMs = 5000
  ): Promise<CommandResult> {
    const instance = this.getInstanceOrThrow(id)
    const adapter = this.getAdapterForInstance(id)

    // Check connection status
    if (instance.status !== 'connected') {
      throw new IntegrationError(
        ErrorCode.COMMAND_FAILED,
        'Cannot send command: integration is not connected',
        { recoverable: true }
      )
    }

    // Check capability
    if (!adapter.capabilities.canSendCommands || !adapter.sendCommand) {
      throw new IntegrationError(
        ErrorCode.COMMAND_FAILED,
        'This adapter does not support commands',
        { recoverable: false }
      )
    }

    const command: IntegrationCommand = {
      id: this.generateUUID(),
      instanceId: id,
      action,
      parameters,
      sentAt: new Date(),
    }

    // Execute with timeout
    const result = await this.executeWithTimeout(
      adapter.sendCommand(command),
      timeoutMs,
      `Command "${action}" timed out after ${timeoutMs}ms`
    )

    return result
  }

  /**
   * Clear all instances (for testing).
   */
  clear(): void {
    this.instances.clear()
    this.adapters.clear()
    this.fullConfigs.clear()
    this.connectionCallbacks.clear()
    this.stateCallbacks.clear()
    this.reconnectAttempts.clear()
    this.initialized = false
  }

  /**
   * T050: Persist instance configuration to storage.
   */
  private persistInstance(id: string): void {
    const instance = this.instances.get(id)
    const fullConfig = this.fullConfigs.get(id)

    if (!instance || !fullConfig) {
      return
    }

    const adapter = this.adapters.get(id)
    if (!adapter) {
      return
    }

    const schema = adapter.getConfigurationSchema()
    const sensitiveFields = new Set(
      schema.fields.filter((f) => f.sensitive).map((f) => f.name)
    )

    IntegrationStorage.save(instance, fullConfig, sensitiveFields)
  }

  /**
   * T051: Load all stored configurations on framework initialization.
   */
  async initialize(): Promise<void> {
    if (this.initialized) {
      return
    }

    const storedConfigs = IntegrationStorage.loadAll()

    for (const stored of storedConfigs) {
      try {
        // T059: Check if adapter is still registered (handles orphaned configs)
        if (!AdapterRegistry.has(stored.adapterId)) {
          console.warn(
            `Skipping orphaned config: adapter "${stored.adapterId}" is no longer registered`
          )
          continue
        }

        // Restore the instance
        this.restoreInstance(stored)

        // T052: Auto-reconnect if previously connected
        if (stored.wasConnected) {
          // Don't await - reconnect in background
          this.attemptReconnect(stored.id).catch((error) => {
            console.warn(`Failed to auto-reconnect ${stored.id}:`, error)
          })
        }
      } catch (error) {
        console.error(`Failed to restore integration ${stored.id}:`, error)
      }
    }

    this.initialized = true
  }

  /**
   * Restore an instance from stored configuration.
   */
  private restoreInstance(stored: {
    id: string
    adapterId: string
    displayName: string
    config: Record<string, unknown>
    createdAt: Date
    updatedAt: Date
  }): void {
    const adapter = AdapterRegistry.getOrThrow(stored.adapterId)
    const validatedConfig = adapter.validateConfig(stored.config)

    const instance: IntegrationInstance = {
      id: stored.id,
      adapterId: stored.adapterId,
      displayName: stored.displayName,
      config: this.sanitizeConfigForClient(stored.config, adapter),
      status: 'disconnected',
      lastConnected: null,
      lastError: null,
      createdAt: stored.createdAt,
      updatedAt: stored.updatedAt,
    }

    this.instances.set(stored.id, instance)
    this.fullConfigs.set(stored.id, stored.config)

    // Clone the adapter for this instance
    const AdapterClass = adapter.constructor as new () => BaseAdapter
    const instanceAdapter = new AdapterClass()
    this.adapters.set(stored.id, instanceAdapter)
    ;(instanceAdapter as BaseAdapter & { _validatedConfig?: unknown })._validatedConfig = validatedConfig
  }

  /**
   * T052/T053: Attempt to reconnect with exponential backoff and jitter.
   */
  private async attemptReconnect(id: string): Promise<void> {
    const maxAttempts = 5
    let attempt = this.reconnectAttempts.get(id) ?? 0

    while (attempt < maxAttempts) {
      try {
        await this.connect(id)
        this.reconnectAttempts.delete(id)
        // T037: Sync state after reconnection
        await this.syncState(id)
        return
      } catch {
        attempt++
        this.reconnectAttempts.set(id, attempt)

        if (attempt >= maxAttempts) {
          console.warn(`Max reconnect attempts reached for ${id}`)
          return
        }

        // T053: Calculate backoff with jitter
        const backoffMs = this.calculateBackoff(attempt)
        console.log(`Reconnect attempt ${attempt} for ${id} failed, retrying in ${backoffMs}ms`)
        await this.delay(backoffMs)
      }
    }
  }

  /**
   * T053: Calculate exponential backoff with jitter.
   * Backoff sequence: 1s, 2s, 4s, 8s, 16s, 30s (capped)
   */
  private calculateBackoff(attempt: number): number {
    const base = Math.min(30000, 1000 * Math.pow(2, attempt - 1))
    const jitter = Math.random() * 1000 // 0-1 second jitter
    return base + jitter
  }

  /**
   * Helper to delay execution.
   */
  private delay(ms: number): Promise<void> {
    return new Promise((resolve) => setTimeout(resolve, ms))
  }

  /**
   * Get the adapter instance for an integration.
   */
  private getAdapterForInstance(id: string): BaseAdapter {
    const adapter = this.adapters.get(id)
    if (!adapter) {
      throw new IntegrationError(
        ErrorCode.INTERNAL_ERROR,
        'Adapter not found for instance',
        { details: { instanceId: id }, recoverable: false }
      )
    }
    return adapter
  }

  /**
   * Update instance status and timestamp.
   */
  private updateInstanceStatus(
    id: string,
    status: ConnectionStatus,
    error?: IntegrationError
  ): void {
    const instance = this.instances.get(id)
    if (instance) {
      instance.status = status
      instance.updatedAt = new Date()
      if (error) {
        instance.lastError = error
      }
      if (status === 'connected') {
        instance.lastConnected = new Date()
        instance.lastError = null
      }
      this.instances.set(id, instance)
    }
  }

  /**
   * Notify listeners of connection status change.
   * T034: Wire adapters to publish events to event bus on state changes.
   */
  private notifyConnectionChange(id: string, status: ConnectionStatus): void {
    // Notify direct callbacks
    const callback = this.connectionCallbacks.get(id)
    if (callback) {
      callback(status)
    }

    // Publish to event bus
    IntegrationEventBus.publishConnectionChange(id, status)
  }

  /**
   * Notify listeners of state updates.
   * T034: Wire adapters to publish events to event bus on state changes.
   */
  private notifyStateChange(id: string, state: IntegrationState): void {
    // Notify direct callbacks
    const callback = this.stateCallbacks.get(id)
    if (callback) {
      callback(state)
    }

    // Publish to event bus
    IntegrationEventBus.publishStateUpdate(id, state)
  }

  /**
   * T037: Fetch current state on reconnection for state synchronization.
   */
  async syncState(id: string): Promise<IntegrationState | null> {
    try {
      const state = await this.fetchState(id)
      this.notifyStateChange(id, state)
      return state
    } catch (error) {
      // Log but don't fail - state sync is best effort
      console.warn(`Failed to sync state for ${id}:`, error)
      return null
    }
  }

  /**
   * T022: Sanitize error to remove sensitive information.
   */
  private sanitizeError(error: unknown): IntegrationError {
    if (error instanceof IntegrationError) {
      return error
    }

    const message = error instanceof Error ? error.message : 'Connection failed'

    // Remove sensitive patterns from error message
    const sanitized = message
      .replace(/password[=:][^\s&]*/gi, 'password=[REDACTED]')
      .replace(/api_?key[=:][^\s&]*/gi, 'apiKey=[REDACTED]')
      .replace(/token[=:][^\s&]*/gi, 'token=[REDACTED]')
      .replace(/secret[=:][^\s&]*/gi, 'secret=[REDACTED]')
      .replace(/\b[A-Za-z0-9+/=]{32,}\b/g, '[CREDENTIAL_REDACTED]')

    return new IntegrationError(
      ErrorCode.CONNECTION_FAILED,
      sanitized,
      { recoverable: true, cause: error }
    )
  }

  /**
   * Remove sensitive fields from config before exposing to client.
   */
  private sanitizeConfigForClient(
    config: Record<string, unknown>,
    adapter: BaseAdapter
  ): Record<string, unknown> {
    const schema = adapter.getConfigurationSchema()
    const sensitiveFields = new Set(
      schema.fields.filter((f) => f.sensitive).map((f) => f.name)
    )

    const sanitized: Record<string, unknown> = {}
    for (const [key, value] of Object.entries(config)) {
      if (sensitiveFields.has(key)) {
        sanitized[key] = '[CONFIGURED]'
      } else {
        sanitized[key] = value
      }
    }

    return sanitized
  }

  /**
   * Execute a promise with timeout.
   */
  private async executeWithTimeout<T>(
    promise: Promise<T>,
    timeoutMs: number,
    timeoutMessage: string
  ): Promise<T> {
    let timeoutId: ReturnType<typeof setTimeout>

    const timeoutPromise = new Promise<never>((_, reject) => {
      timeoutId = setTimeout(() => {
        reject(
          new IntegrationError(ErrorCode.COMMAND_TIMEOUT, timeoutMessage, {
            recoverable: true,
          })
        )
      }, timeoutMs)
    })

    try {
      const result = await Promise.race([promise, timeoutPromise])
      clearTimeout(timeoutId!)
      return result
    } catch (error) {
      clearTimeout(timeoutId!)
      throw error
    }
  }

  /**
   * Generate a UUID v4.
   */
  private generateUUID(): string {
    return crypto.randomUUID()
  }
}

/**
 * Singleton integration manager instance.
 */
export const IntegrationManager = globalSingleton('integrationManager', () => new IntegrationManagerClass())

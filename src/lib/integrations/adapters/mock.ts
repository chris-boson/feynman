import { z } from 'zod'
import { BaseAdapter } from './base'
import {
  AdapterCapabilities,
  AdapterCategory,
  CommandResult,
  ErrorCode,
  IntegrationCommand,
  IntegrationError,
  IntegrationState,
} from '../types'

const mockConfigSchema = z.object({
  host: z.string().url().describe('Mock server URL'),
  apiKey: z.string().min(1).describe('API key for authentication'),
  pollInterval: z.number().min(1000).max(60000).default(10000).optional(),
  simulateErrors: z.boolean().default(false).optional(),
})

type MockConfig = z.infer<typeof mockConfigSchema>

/**
 * Mock adapter for testing the integration framework.
 *
 * Simulates a home automation device with configurable behavior.
 * Useful for development and unit/integration testing.
 */
export class MockAdapter extends BaseAdapter<MockConfig> {
  readonly id: string = 'mock'
  readonly name: string = 'Mock Adapter'
  readonly description: string = 'Mock adapter for testing the integration framework'
  readonly category: AdapterCategory = 'other'
  readonly configSchema = mockConfigSchema

  readonly capabilities: AdapterCapabilities = {
    canFetchState: true,
    canSendCommands: true,
    canSubscribe: true,
    pollInterval: 10000,
  }

  private connected = false
  private subscriptionCallback: ((state: IntegrationState) => void) | null = null
  private subscriptionInterval: ReturnType<typeof setInterval> | null = null
  private mockState: IntegrationState = {
    online: true,
    lastUpdated: new Date(),
    power: 1500,
    energy: 42.5,
    temperature: 22.3,
  }

  async connect(config: MockConfig): Promise<void> {
    this.log('info', 'Connecting to mock device', { host: config.host })

    // Simulate connection delay
    await this.delay(100)

    if (config.simulateErrors) {
      throw new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        'Simulated connection failure',
        { recoverable: true }
      )
    }

    this.config = config
    this.connected = true
    this.log('info', 'Connected to mock device')
  }

  async disconnect(): Promise<void> {
    this.log('info', 'Disconnecting from mock device')

    if (this.subscriptionInterval) {
      clearInterval(this.subscriptionInterval)
      this.subscriptionInterval = null
    }
    this.subscriptionCallback = null
    this.connected = false
    this.config = null

    this.log('info', 'Disconnected from mock device')
  }

  async fetchState(): Promise<IntegrationState> {
    if (!this.connected) {
      throw new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        'Not connected to mock device',
        { recoverable: true }
      )
    }

    // Simulate API call delay
    await this.delay(50)

    // Update mock state with some variation
    const currentPower = typeof this.mockState.power === 'number' ? this.mockState.power : 0
    const currentTemp = typeof this.mockState.temperature === 'number' ? this.mockState.temperature : 20
    this.mockState = {
      ...this.mockState,
      lastUpdated: new Date(),
      power: currentPower + (Math.random() - 0.5) * 100,
      temperature: currentTemp + (Math.random() - 0.5) * 0.5,
    }

    return { ...this.mockState }
  }

  async sendCommand(command: IntegrationCommand): Promise<CommandResult> {
    if (!this.connected) {
      throw new IntegrationError(
        ErrorCode.COMMAND_FAILED,
        'Not connected to mock device',
        { recoverable: true }
      )
    }

    this.log('info', 'Executing command', {
      action: command.action,
      parameters: command.parameters,
    })

    // Simulate command execution delay
    await this.delay(100)

    // Handle known commands
    switch (command.action) {
      case 'setPower':
        if (typeof command.parameters?.value === 'number') {
          this.mockState.power = command.parameters.value
        }
        break
      case 'setTemperature':
        if (typeof command.parameters?.value === 'number') {
          this.mockState.temperature = command.parameters.value
        }
        break
      case 'toggle':
        this.mockState.online = !this.mockState.online
        break
      case 'fail':
        // Intentional failure for testing
        throw new IntegrationError(
          ErrorCode.COMMAND_FAILED,
          'Simulated command failure',
          { recoverable: false }
        )
      default:
        // Accept unknown commands for flexibility
        break
    }

    return {
      commandId: command.id,
      success: true,
      response: { acknowledged: true, state: this.mockState },
      completedAt: new Date(),
    }
  }

  async subscribe(
    callback: (state: IntegrationState) => void
  ): Promise<() => void> {
    if (!this.connected) {
      throw new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        'Not connected to mock device',
        { recoverable: true }
      )
    }

    this.subscriptionCallback = callback

    // Emit state updates at the configured poll interval
    const interval = this.config?.pollInterval ?? this.capabilities.pollInterval ?? 10000
    this.subscriptionInterval = setInterval(async () => {
      if (this.subscriptionCallback && this.connected) {
        const state = await this.fetchState()
        this.subscriptionCallback(state)
      }
    }, interval)

    // Emit initial state
    callback(await this.fetchState())

    return () => {
      if (this.subscriptionInterval) {
        clearInterval(this.subscriptionInterval)
        this.subscriptionInterval = null
      }
      this.subscriptionCallback = null
    }
  }

  /**
   * Helper to simulate async delays
   */
  private delay(ms: number): Promise<void> {
    return new Promise((resolve) => setTimeout(resolve, ms))
  }

  /**
   * Test helper: set mock state directly
   */
  setMockState(state: Partial<IntegrationState>): void {
    this.mockState = { ...this.mockState, ...state, lastUpdated: new Date() }
  }

  /**
   * Test helper: trigger a state update to subscribers
   */
  triggerStateUpdate(): void {
    if (this.subscriptionCallback) {
      this.subscriptionCallback({ ...this.mockState })
    }
  }
}

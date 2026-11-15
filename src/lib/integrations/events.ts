import { IntegrationEvent, IntegrationState, ConnectionStatus, IntegrationError } from './types'
import { globalSingleton } from './singleton'

type EventCallback = (event: IntegrationEvent) => void
type Unsubscribe = () => void

/**
 * Event bus for integration events.
 *
 * Provides pub/sub pattern for real-time integration updates.
 * Supports filtering by integration ID.
 */
class IntegrationEventBusClass {
  private subscribers = new Map<string, Set<EventCallback>>()
  private globalSubscribers = new Set<EventCallback>()
  private eventCounter = 0

  /**
   * Subscribe to events from a specific integration.
   * @param integrationId The integration to subscribe to, or '*' for all
   * @param callback Function to call when events arrive
   * @returns Unsubscribe function
   */
  subscribe(
    integrationId: string | '*',
    callback: EventCallback
  ): Unsubscribe {
    if (integrationId === '*') {
      this.globalSubscribers.add(callback)
      return () => this.globalSubscribers.delete(callback)
    }

    let subscribers = this.subscribers.get(integrationId)
    if (!subscribers) {
      subscribers = new Set()
      this.subscribers.set(integrationId, subscribers)
    }
    subscribers.add(callback)

    return () => {
      const subs = this.subscribers.get(integrationId)
      if (subs) {
        subs.delete(callback)
        if (subs.size === 0) {
          this.subscribers.delete(integrationId)
        }
      }
    }
  }

  /**
   * Subscribe to events from multiple integrations.
   * @param integrationIds Array of integration IDs, or empty for all
   * @param callback Function to call when events arrive
   * @returns Unsubscribe function
   */
  subscribeMultiple(
    integrationIds: string[],
    callback: EventCallback
  ): Unsubscribe {
    if (integrationIds.length === 0) {
      return this.subscribe('*', callback)
    }

    const unsubscribes = integrationIds.map((id) =>
      this.subscribe(id, callback)
    )

    return () => unsubscribes.forEach((unsub) => unsub())
  }

  /**
   * Publish an event to subscribers.
   * @param event The event to publish
   */
  publish(event: IntegrationEvent): void {
    // Notify specific subscribers
    const subscribers = this.subscribers.get(event.instanceId)
    if (subscribers) {
      subscribers.forEach((callback) => {
        try {
          callback(event)
        } catch (error) {
          console.error('Error in event subscriber:', error)
        }
      })
    }

    // Notify global subscribers
    this.globalSubscribers.forEach((callback) => {
      try {
        callback(event)
      } catch (error) {
        console.error('Error in global event subscriber:', error)
      }
    })
  }

  /**
   * Create and publish a state update event.
   */
  publishStateUpdate(instanceId: string, state: IntegrationState): void {
    const event: IntegrationEvent = {
      id: this.generateEventId(),
      instanceId,
      type: 'state_update',
      payload: state,
      timestamp: new Date(),
    }
    this.publish(event)
  }

  /**
   * Create and publish a connection status change event.
   */
  publishConnectionChange(
    instanceId: string,
    status: ConnectionStatus
  ): void {
    const event: IntegrationEvent = {
      id: this.generateEventId(),
      instanceId,
      type: 'connection_changed',
      payload: { online: status === 'connected', lastUpdated: new Date(), status },
      timestamp: new Date(),
    }
    this.publish(event)
  }

  /**
   * Create and publish an error event.
   */
  publishError(instanceId: string, error: IntegrationError): void {
    const event: IntegrationEvent = {
      id: this.generateEventId(),
      instanceId,
      type: 'error',
      payload: error,
      timestamp: new Date(),
    }
    this.publish(event)
  }

  /**
   * Get the number of subscribers for an integration.
   */
  subscriberCount(integrationId: string): number {
    const specific = this.subscribers.get(integrationId)?.size ?? 0
    return specific + this.globalSubscribers.size
  }

  /**
   * Get total subscriber count across all integrations.
   */
  totalSubscriberCount(): number {
    let count = this.globalSubscribers.size
    this.subscribers.forEach((subscribers) => {
      count += subscribers.size
    })
    return count
  }

  /**
   * Clear all subscribers.
   * Primarily for testing purposes.
   */
  clear(): void {
    this.subscribers.clear()
    this.globalSubscribers.clear()
  }

  /**
   * Generate a unique event ID.
   */
  private generateEventId(): string {
    this.eventCounter++
    return `evt_${Date.now()}_${this.eventCounter}`
  }
}

/**
 * Singleton event bus instance.
 */
export const IntegrationEventBus = globalSingleton('integrationEventBus', () => new IntegrationEventBusClass())

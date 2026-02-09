import { describe, it, expect, beforeEach, vi } from 'vitest'
import { IntegrationEventBus } from '@/lib/integrations/events'
import { IntegrationEvent, IntegrationError, ErrorCode } from '@/lib/integrations/types'

describe('IntegrationEventBus', () => {
  beforeEach(() => {
    IntegrationEventBus.clear()
  })

  // T038: Unit test for IntegrationEventBus pub/sub operations
  describe('pub/sub operations', () => {
    it('subscribes to events and receives published events', () => {
      const callback = vi.fn()
      const instanceId = 'test-instance-1'

      IntegrationEventBus.subscribe(instanceId, callback)

      const event: IntegrationEvent = {
        id: 'evt_1',
        instanceId,
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      }

      IntegrationEventBus.publish(event)

      expect(callback).toHaveBeenCalledTimes(1)
      expect(callback).toHaveBeenCalledWith(event)
    })

    it('unsubscribes from events', () => {
      const callback = vi.fn()
      const instanceId = 'test-instance-1'

      const unsubscribe = IntegrationEventBus.subscribe(instanceId, callback)
      unsubscribe()

      IntegrationEventBus.publish({
        id: 'evt_1',
        instanceId,
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      expect(callback).not.toHaveBeenCalled()
    })

    it('publishes state update events', () => {
      const callback = vi.fn()
      const instanceId = 'test-instance-1'

      IntegrationEventBus.subscribe(instanceId, callback)
      IntegrationEventBus.publishStateUpdate(instanceId, {
        online: true,
        lastUpdated: new Date(),
        temperature: 22.5,
      })

      expect(callback).toHaveBeenCalledTimes(1)
      const event = callback.mock.calls[0][0] as IntegrationEvent
      expect(event.type).toBe('state_update')
      expect(event.payload).toMatchObject({ online: true, temperature: 22.5 })
    })

    it('publishes connection change events', () => {
      const callback = vi.fn()
      const instanceId = 'test-instance-1'

      IntegrationEventBus.subscribe(instanceId, callback)
      IntegrationEventBus.publishConnectionChange(instanceId, 'connected')

      expect(callback).toHaveBeenCalledTimes(1)
      const event = callback.mock.calls[0][0] as IntegrationEvent
      expect(event.type).toBe('connection_changed')
    })

    it('publishes error events', () => {
      const callback = vi.fn()
      const instanceId = 'test-instance-1'

      IntegrationEventBus.subscribe(instanceId, callback)
      const error = new IntegrationError(
        ErrorCode.CONNECTION_FAILED,
        'Test error'
      )
      IntegrationEventBus.publishError(instanceId, error)

      expect(callback).toHaveBeenCalledTimes(1)
      const event = callback.mock.calls[0][0] as IntegrationEvent
      expect(event.type).toBe('error')
    })

    it('supports global subscription with wildcard', () => {
      const callback = vi.fn()

      IntegrationEventBus.subscribe('*', callback)

      IntegrationEventBus.publish({
        id: 'evt_1',
        instanceId: 'instance-1',
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      IntegrationEventBus.publish({
        id: 'evt_2',
        instanceId: 'instance-2',
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      expect(callback).toHaveBeenCalledTimes(2)
    })

    it('supports subscribing to multiple integrations', () => {
      const callback = vi.fn()

      IntegrationEventBus.subscribeMultiple(
        ['instance-1', 'instance-2'],
        callback
      )

      IntegrationEventBus.publish({
        id: 'evt_1',
        instanceId: 'instance-1',
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      IntegrationEventBus.publish({
        id: 'evt_2',
        instanceId: 'instance-2',
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      IntegrationEventBus.publish({
        id: 'evt_3',
        instanceId: 'instance-3',
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      // Should receive events from instance-1 and instance-2, but not instance-3
      expect(callback).toHaveBeenCalledTimes(2)
    })

    it('reports subscriber count correctly', () => {
      const callback1 = vi.fn()
      const callback2 = vi.fn()

      expect(IntegrationEventBus.subscriberCount('instance-1')).toBe(0)

      IntegrationEventBus.subscribe('instance-1', callback1)
      expect(IntegrationEventBus.subscriberCount('instance-1')).toBe(1)

      IntegrationEventBus.subscribe('instance-1', callback2)
      expect(IntegrationEventBus.subscriberCount('instance-1')).toBe(2)
    })

    it('handles errors in callbacks gracefully', () => {
      const errorCallback = vi.fn(() => {
        throw new Error('Callback error')
      })
      const normalCallback = vi.fn()

      IntegrationEventBus.subscribe('instance-1', errorCallback)
      IntegrationEventBus.subscribe('instance-1', normalCallback)

      const consoleSpy = vi.spyOn(console, 'error').mockImplementation(() => {})

      IntegrationEventBus.publish({
        id: 'evt_1',
        instanceId: 'instance-1',
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      // Both callbacks should be called despite error
      expect(errorCallback).toHaveBeenCalled()
      expect(normalCallback).toHaveBeenCalled()
      expect(consoleSpy).toHaveBeenCalled()

      consoleSpy.mockRestore()
    })
  })

  // T039: Unit test for event filtering by integration ID
  describe('event filtering by integration ID', () => {
    it('only delivers events to subscribers of that integration', () => {
      const callback1 = vi.fn()
      const callback2 = vi.fn()

      IntegrationEventBus.subscribe('instance-1', callback1)
      IntegrationEventBus.subscribe('instance-2', callback2)

      IntegrationEventBus.publish({
        id: 'evt_1',
        instanceId: 'instance-1',
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      expect(callback1).toHaveBeenCalledTimes(1)
      expect(callback2).not.toHaveBeenCalled()
    })

    it('delivers events to both specific and global subscribers', () => {
      const specificCallback = vi.fn()
      const globalCallback = vi.fn()

      IntegrationEventBus.subscribe('instance-1', specificCallback)
      IntegrationEventBus.subscribe('*', globalCallback)

      IntegrationEventBus.publish({
        id: 'evt_1',
        instanceId: 'instance-1',
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      expect(specificCallback).toHaveBeenCalledTimes(1)
      expect(globalCallback).toHaveBeenCalledTimes(1)
    })

    it('does not deliver events to unsubscribed integrations', () => {
      const callback = vi.fn()

      IntegrationEventBus.subscribe('instance-1', callback)

      IntegrationEventBus.publish({
        id: 'evt_1',
        instanceId: 'instance-2', // Different instance
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      expect(callback).not.toHaveBeenCalled()
    })

    it('subscribeMultiple with empty array subscribes to all', () => {
      const callback = vi.fn()

      IntegrationEventBus.subscribeMultiple([], callback)

      IntegrationEventBus.publish({
        id: 'evt_1',
        instanceId: 'any-instance',
        type: 'state_update',
        payload: { online: true, lastUpdated: new Date() },
        timestamp: new Date(),
      })

      expect(callback).toHaveBeenCalledTimes(1)
    })

    it('cleans up empty subscriber sets after unsubscribe', () => {
      const callback = vi.fn()

      const unsub1 = IntegrationEventBus.subscribe('instance-1', callback)
      expect(IntegrationEventBus.subscriberCount('instance-1')).toBe(1)

      unsub1()
      expect(IntegrationEventBus.subscriberCount('instance-1')).toBe(0)
    })
  })
})

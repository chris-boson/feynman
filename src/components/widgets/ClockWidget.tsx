'use client'

import { useState, useEffect } from 'react'
import type { WidgetProps } from '@/lib/widget-types'

/**
 * Clock widget displaying current time.
 */
export function ClockWidget({ widget }: WidgetProps) {
  const [time, setTime] = useState<Date | null>(null)

  const format = (widget.config.format as '12h' | '24h') || '24h'
  const showSeconds = (widget.config.showSeconds as boolean) ?? true

  useEffect(() => {
    // Set initial time on mount
    setTime(new Date())

    const interval = setInterval(() => {
      setTime(new Date())
    }, 1000)

    return () => clearInterval(interval)
  }, [])

  if (!time) {
    return (
      <div className="flex h-full w-full items-center justify-center">
        <div className="h-8 w-24 animate-pulse rounded bg-muted" />
      </div>
    )
  }

  const formatTime = (date: Date) => {
    if (format === '12h') {
      const hours = date.getHours()
      const minutes = date.getMinutes().toString().padStart(2, '0')
      const seconds = date.getSeconds().toString().padStart(2, '0')
      const period = hours >= 12 ? 'PM' : 'AM'
      const displayHours = hours % 12 || 12

      return showSeconds
        ? `${displayHours}:${minutes}:${seconds} ${period}`
        : `${displayHours}:${minutes} ${period}`
    }

    const hours = date.getHours().toString().padStart(2, '0')
    const minutes = date.getMinutes().toString().padStart(2, '0')
    const seconds = date.getSeconds().toString().padStart(2, '0')

    return showSeconds ? `${hours}:${minutes}:${seconds}` : `${hours}:${minutes}`
  }

  const formatDate = (date: Date) => {
    return date.toLocaleDateString(undefined, {
      weekday: 'short',
      month: 'short',
      day: 'numeric',
    })
  }

  return (
    <div className="flex h-full w-full flex-col items-center justify-center p-4">
      <time
        dateTime={time.toISOString()}
        className="font-mono text-3xl font-bold tabular-nums tracking-tight"
      >
        {formatTime(time)}
      </time>
      <p className="mt-1 text-sm text-muted-foreground">{formatDate(time)}</p>
    </div>
  )
}

/**
 * Icon for the clock widget in the catalog.
 */
export function ClockIcon({ className }: { className?: string }) {
  return (
    <svg
      xmlns="http://www.w3.org/2000/svg"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
    >
      <circle cx="12" cy="12" r="10" />
      <polyline points="12 6 12 12 16 14" />
    </svg>
  )
}

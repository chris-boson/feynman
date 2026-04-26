import { cn } from '@/lib/utils'
import type { ConnectionStatus } from '@/lib/integrations/types'

const STATUS_CONFIG: Record<ConnectionStatus, { label: string; dot: string; badge: string }> = {
  connected:    { label: 'Connected',    dot: 'bg-green-500',  badge: 'bg-green-50 text-green-700 ring-green-600/20' },
  connecting:   { label: 'Connecting…',  dot: 'bg-amber-400 animate-pulse', badge: 'bg-amber-50 text-amber-700 ring-amber-600/20' },
  disconnected: { label: 'Disconnected', dot: 'bg-muted-foreground/40', badge: 'bg-muted text-muted-foreground ring-border' },
  error:        { label: 'Error',        dot: 'bg-destructive', badge: 'bg-destructive/10 text-destructive ring-destructive/20' },
}

export function StatusBadge({ status }: { status: ConnectionStatus }) {
  const cfg = STATUS_CONFIG[status]
  return (
    <span className={cn('inline-flex items-center gap-1.5 rounded-full px-2 py-0.5 text-xs font-medium ring-1 ring-inset', cfg.badge)}>
      <span className={cn('h-1.5 w-1.5 rounded-full', cfg.dot)} />
      {cfg.label}
    </span>
  )
}

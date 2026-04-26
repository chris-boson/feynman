import type { IntegrationInstance } from '@/lib/integrations/types'
import { StatusBadge } from './StatusBadge'

interface IntegrationCardProps {
  instance: IntegrationInstance
  onConnect: () => void
  onDisconnect: () => void
  onDelete: () => void
  onEdit: () => void
  loading: boolean
}

const CATEGORY_ICONS: Record<string, React.ReactNode> = {
  solar: (
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-5 w-5 text-yellow-500" aria-hidden="true">
      <circle cx="12" cy="12" r="4" />
      <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41" />
    </svg>
  ),
}

const DEFAULT_ICON = (
  <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-5 w-5 text-muted-foreground" aria-hidden="true">
    <circle cx="12" cy="12" r="4" />
    <path d="M12 2v4M12 18v4M4.93 4.93l2.83 2.83M16.24 16.24l2.83 2.83M2 12h4M18 12h4M4.93 19.07l2.83-2.83M16.24 7.76l2.83-2.83" />
  </svg>
)

export function IntegrationCard({ instance, onConnect, onDisconnect, onDelete, onEdit, loading }: IntegrationCardProps) {
  const isConnected = instance.status === 'connected'
  const isConnecting = instance.status === 'connecting'
  const canToggle = !loading && !isConnecting

  return (
    <div className="flex items-start justify-between rounded-lg border bg-card p-4 shadow-sm">
      <div className="flex items-start gap-3 min-w-0">
        <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-md bg-muted">
          {CATEGORY_ICONS[instance.adapterId] ?? DEFAULT_ICON}
        </div>
        <div className="min-w-0">
          <div className="flex items-center gap-2 flex-wrap">
            <span className="font-medium truncate">{instance.displayName}</span>
            <StatusBadge status={instance.status} />
          </div>
          <p className="mt-0.5 text-sm text-muted-foreground capitalize">{instance.adapterId.replace(/-/g, ' ')}</p>
          {instance.lastError && (
            <p className="mt-1 text-xs text-destructive line-clamp-1" title={instance.lastError.message}>
              {instance.lastError.message}
            </p>
          )}
          {instance.lastConnected && isConnected && (
            <p className="mt-0.5 text-xs text-muted-foreground">
              Connected {new Date(instance.lastConnected).toLocaleTimeString()}
            </p>
          )}
        </div>
      </div>

      <div className="flex items-center gap-2 ml-4 shrink-0">
        <button
          type="button"
          onClick={isConnected ? onDisconnect : onConnect}
          disabled={!canToggle}
          className="rounded-md bg-primary px-3 py-1.5 text-xs font-medium text-primary-foreground hover:bg-primary/90 disabled:cursor-not-allowed disabled:opacity-50 focus:outline-none focus:ring-2 focus:ring-primary focus:ring-offset-1"
        >
          {isConnecting ? 'Connecting…' : isConnected ? 'Disconnect' : 'Connect'}
        </button>
        <button
          type="button"
          onClick={onEdit}
          disabled={loading}
          className="rounded-md p-1.5 text-muted-foreground hover:bg-muted disabled:opacity-50 focus:outline-none focus:ring-2 focus:ring-ring focus:ring-offset-1"
          aria-label={`Edit ${instance.displayName}`}
        >
          <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-4 w-4" aria-hidden="true">
            <path d="M17 3a2.85 2.83 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5Z" />
          </svg>
        </button>
        <button
          type="button"
          onClick={onDelete}
          disabled={loading}
          className="rounded-md p-1.5 text-muted-foreground hover:bg-destructive/10 hover:text-destructive disabled:opacity-50 focus:outline-none focus:ring-2 focus:ring-destructive focus:ring-offset-1"
          aria-label={`Delete ${instance.displayName}`}
        >
          <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-4 w-4" aria-hidden="true">
            <path d="M3 6h18" />
            <path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6" />
            <path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2" />
          </svg>
        </button>
      </div>
    </div>
  )
}

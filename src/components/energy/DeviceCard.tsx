import Link from 'next/link'
import type { ReactNode } from 'react'
import type { IntegrationView } from '@/hooks/useIntegrationState'

interface DeviceCardProps {
  title: string
  view: Pick<IntegrationView<unknown>, 'status' | 'stale' | 'error' | 'state'>
  missingText: string
  children: ReactNode
}

function StatusPill({ label, tone }: { label: string; tone: 'amber' | 'red' }) {
  const tones = {
    amber: 'bg-amber-100 text-amber-800 dark:bg-amber-900/40 dark:text-amber-300',
    red: 'bg-red-100 text-red-800 dark:bg-red-900/40 dark:text-red-300',
  }
  return <span className={`rounded-full px-2 py-0.5 text-xs font-medium ${tones[tone]}`}>{label}</span>
}

export function DeviceCard({ title, view, missingText, children }: DeviceCardProps) {
  const offline = view.status === 'error' || view.status === 'disconnected'

  return (
    <section className="rounded-lg border border-border bg-card p-4 text-card-foreground">
      <header className="mb-3 flex items-center justify-between gap-2">
        <h2 className="text-sm font-semibold">{title}</h2>
        {offline ? <StatusPill label="Offline" tone="red" /> : view.stale && <StatusPill label="Stale" tone="amber" />}
      </header>
      {view.status === 'missing' ? (
        <p className="text-sm text-muted-foreground">
          {missingText}{' '}
          <Link href="/integrations" className="font-medium text-foreground underline underline-offset-2">
            Add it under Integrations
          </Link>
        </p>
      ) : view.state === null ? (
        view.error ? (
          <p className="text-sm text-destructive">{view.error}</p>
        ) : (
          <div className="space-y-2" aria-label="Loading">
            {[0, 1, 2].map((i) => (
              <div key={i} className="h-5 animate-pulse rounded bg-muted" />
            ))}
          </div>
        )
      ) : (
        <div className={view.stale || offline ? 'opacity-60' : undefined}>{children}</div>
      )}
    </section>
  )
}

export function Stat({ label, value, note }: { label: string; value: string; note?: string }) {
  return (
    <div className="flex items-baseline justify-between gap-3 border-b border-border py-1.5 last:border-0">
      <span className="text-sm text-muted-foreground">{label}</span>
      <span className="text-right text-sm font-medium tabular-nums">
        {value}
        {note && <span className="ml-1.5 text-xs font-normal text-muted-foreground">{note}</span>}
      </span>
    </div>
  )
}

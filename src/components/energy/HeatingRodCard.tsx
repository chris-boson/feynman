import type { IntegrationView } from '@/hooks/useIntegrationState'
import type { MyPvState } from '@/lib/integrations/adapters/mypv/types'
import { formatTemp, formatW } from '@/lib/energy/format'
import { DeviceCard, Stat } from './DeviceCard'

export function HeatingRodCard({ view }: { view: IntegrationView<MyPvState> }) {
  const s = view.state
  const scaleNote = s && !s.tempScaleVerified ? 'scale unverified' : undefined

  return (
    <DeviceCard title="Heating rod" view={view} missingText="No heating rod in feynman.config.json.">
      {s && (
        <>
          <Stat label="Power" value={formatW(s.powerW)} note={s.boostActive ? 'boost' : undefined} />
          <Stat label="Water" value={formatTemp(s.waterTempC)} note={scaleNote} />
          <Stat label="Target" value={formatTemp(s.targetTempC)} />
          <p className="mt-2 truncate text-xs text-muted-foreground" title={s.controlState ?? undefined}>
            {s.controlState ?? '—'}
          </p>
        </>
      )}
    </DeviceCard>
  )
}

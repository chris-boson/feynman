'use client'

import { useHome } from '@/hooks/useHome'
import { EnergyView } from './EnergyView'
import { HistoryPanel } from './HistoryPanel'

export function EnergyPage() {
  const home = useHome()
  return (
    <div className="space-y-4">
      <EnergyView home={home} />
      <HistoryPanel />
    </div>
  )
}

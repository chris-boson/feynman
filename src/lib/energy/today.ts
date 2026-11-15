import type { KostalEnergyStats } from '../integrations/adapters/kostal/types'

export type TotalKey = 'solar' | 'house' | 'bought' | 'fedIn' | 'batteryIn' | 'batteryOut' | 'selfSufficiency'

export interface Total {
  key: TotalKey
  label: string
  value: number | null
  unit: 'Wh' | '%'
}

export function todayTotals(stats: KostalEnergyStats | null): Total[] {
  if (!stats) return []
  return [
    { key: 'solar', label: 'Solar', value: stats.solarTodayWh, unit: 'Wh' },
    { key: 'house', label: 'House', value: stats.homeConsumptionTodayWh, unit: 'Wh' },
    { key: 'bought', label: 'Bought', value: stats.gridImportTodayWh, unit: 'Wh' },
    { key: 'fedIn', label: 'Fed in', value: stats.gridFeedInTodayWh, unit: 'Wh' },
    { key: 'batteryIn', label: 'Battery in', value: stats.batteryChargeTodayWh, unit: 'Wh' },
    { key: 'batteryOut', label: 'Battery out', value: stats.batteryDischargeTodayWh, unit: 'Wh' },
    { key: 'selfSufficiency', label: 'Self-sufficient', value: stats.autarkyPercent, unit: '%' },
  ]
}

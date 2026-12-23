import type { ProcessDataResponse } from '@/lib/integrations/adapters/kostal/client'

// Trimmed copies of real responses from the inverter (2026-11-15): 1.4 kW PV, battery empty, 0.4 kW import.
export const REAL_LIVE_DATA: ProcessDataResponse[] = [
  {
    moduleid: 'devices:local',
    processdata: [
      { id: 'Grid_P', value: 444 },
      { id: 'Home_P', value: 1824 },
      { id: 'HomePv_P', value: 1376 },
      { id: 'HomeGrid_P', value: 446 },
      { id: 'HomeBat_P', value: 0 },
      { id: 'PV2Bat_P', value: 4 },
      { id: 'Grid2Bat_P', value: 0 },
      { id: 'Bat2Grid_P', value: 0 },
    ],
  },
  { moduleid: 'devices:local:pv1', processdata: [{ id: 'P', value: 1425.4 }] },
  { moduleid: 'devices:local:pv2', processdata: [{ id: 'P', value: -0.1 }] },
  {
    moduleid: 'devices:local:battery',
    processdata: [
      { id: 'SoC', value: 5 },
      { id: 'P', value: -1 },
      { id: 'WorkCapacity', value: 8759.9998474121 },
    ],
  },
]

export const REAL_STATS_DATA: ProcessDataResponse[] = [
  {
    moduleid: 'scb:statistic:EnergyFlow',
    processdata: [
      { id: 'Statistic:Yield:Day', value: 956.7 },
      { id: 'Statistic:EnergyPv1:Day', value: 1358.4 },
      { id: 'Statistic:EnergyPv2:Day', value: 0 },
      { id: 'Statistic:EnergyHome:Day', value: 35485.1 },
      { id: 'Statistic:EnergyHomePv:Day', value: 947.3 },
      { id: 'Statistic:EnergyHomeBat:Day', value: 7.6 },
      { id: 'Statistic:EnergyHomeGrid:Day', value: 34529.5 },
      { id: 'Statistic:EnergyChargePv:Day', value: 281.1 },
      { id: 'Statistic:EnergyDischarge:Day', value: 8.2 },
      { id: 'Statistic:Autarky:Day', value: 2.7 },
      { id: 'Statistic:OwnConsumptionRate:Day', value: 99.8 },
      { id: 'Statistic:CO2Saving:Day', value: 669.7 },
    ],
  },
]

export function liveData(overrides: {
  local?: Record<string, number>
  pv?: number[]
  battery?: Record<string, number> | null
}): ProcessDataResponse[] {
  const local = overrides.local ?? { Home_P: 1500, Grid_P: 500 }
  const result: ProcessDataResponse[] = [
    {
      moduleid: 'devices:local',
      processdata: Object.entries(local).map(([id, value]) => ({ id, value })),
    },
  ]
  ;(overrides.pv ?? [2000]).forEach((p, i) =>
    result.push({ moduleid: `devices:local:pv${i + 1}`, processdata: [{ id: 'P', value: p }] })
  )
  if (overrides.battery) {
    result.push({
      moduleid: 'devices:local:battery',
      processdata: Object.entries(overrides.battery).map(([id, value]) => ({ id, value })),
    })
  }
  return result
}

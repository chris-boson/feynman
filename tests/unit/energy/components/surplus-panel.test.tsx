import { afterEach, describe, expect, it } from 'vitest'
import { cleanup, render, screen } from '@testing-library/react'
import { SurplusPanel } from '@/components/energy/SurplusPanel'
import { computeSurplus } from '@/lib/energy/surplus'

afterEach(cleanup)

const off = { charging: false, w: null }

describe('SurplusPanel', () => {
  it('without data shows a dash', () => {
    render(<SurplusPanel surplus={null} />)
    expect(screen.getByLabelText('Spare solar for the car').textContent).toContain('—')
  })

  it('says when there is enough sun for the car', () => {
    render(<SurplusPanel surplus={computeSurplus({ solarW: 6800, gridW: -4500, batteryW: 0, rodW: 0, car: off, minChargeW: 4100 })} />)
    expect(screen.getByText(/Enough to charge on sun/)).toBeTruthy()
  })

  it('says how much is missing', () => {
    render(<SurplusPanel surplus={computeSurplus({ solarW: 2000, gridW: -900, batteryW: -600, rodW: 0, car: off, minChargeW: 4100 })} />)
    expect(screen.getByText("2.6 kW short of the car's 4.1 kW minimum")).toBeTruthy()
  })
})

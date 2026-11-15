import { EnergyDashboard } from '@/components/energy/EnergyDashboard'

export const metadata = { title: 'Energy — Feynman' }

export default function EnergyPage() {
  return (
    <main className="mx-auto max-w-screen-xl p-4 sm:p-6 md:p-8">
      <h1 className="mb-4 text-lg font-semibold">Energy</h1>
      <EnergyDashboard />
    </main>
  )
}

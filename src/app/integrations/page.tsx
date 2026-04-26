import { IntegrationsList } from '@/components/integrations/IntegrationsList'

export const metadata = { title: 'Integrations — Feynman' }

export default function IntegrationsPage() {
  return (
    <main className="mx-auto max-w-screen-xl p-4 sm:p-6 md:p-8">
      <IntegrationsList />
    </main>
  )
}

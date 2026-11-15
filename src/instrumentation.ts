export async function register() {
  // Storage and the device clients need Node APIs; the edge runtime also calls register().
  if (process.env.NEXT_RUNTIME === 'nodejs') {
    const { startIntegrations } = await import('./lib/integrations/bootstrap')
    await startIntegrations()
  }
}

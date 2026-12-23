export async function register() {
  // The device clients need Node APIs; the edge runtime also calls register().
  if (process.env.NEXT_RUNTIME === 'nodejs') {
    const { startHome } = await import('./lib/integrations/server')
    startHome()
  }
}

export default function OfflinePage() {
  return (
    <main className="flex min-h-screen flex-col items-center justify-center p-4 sm:p-8 md:p-24">
      <div className="w-full max-w-5xl text-center">
        <h1 className="text-3xl font-bold tracking-tight sm:text-4xl">
          You&apos;re Offline
        </h1>
        <p className="mt-4 text-muted-foreground">
          Please check your internet connection and try again.
        </p>
      </div>
    </main>
  )
}

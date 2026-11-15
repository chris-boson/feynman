'use client'

import Link from 'next/link'
import { usePathname } from 'next/navigation'
import { cn } from '@/lib/utils'

const NAV_LINKS = [
  {
    href: '/',
    label: 'Dashboard',
    icon: (
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-4 w-4" aria-hidden="true">
        <rect width="7" height="9" x="3" y="3" rx="1" />
        <rect width="7" height="5" x="14" y="3" rx="1" />
        <rect width="7" height="9" x="14" y="12" rx="1" />
        <rect width="7" height="5" x="3" y="16" rx="1" />
      </svg>
    ),
  },
  {
    href: '/energy',
    label: 'Energy',
    icon: (
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-4 w-4" aria-hidden="true">
        <path d="M13 2 3 14h9l-1 8 10-12h-9l1-8z" />
      </svg>
    ),
  },
  {
    href: '/integrations',
    label: 'Integrations',
    icon: (
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="h-4 w-4" aria-hidden="true">
        <path d="M12 2v4" />
        <path d="m6.343 6.343-2.828-2.828" />
        <path d="M2 12h4" />
        <path d="m6.343 17.657-2.828 2.828" />
        <path d="M12 18v4" />
        <path d="m17.657 17.657 2.828 2.828" />
        <path d="M18 12h4" />
        <path d="m17.657 6.343 2.828-2.828" />
        <circle cx="12" cy="12" r="4" />
      </svg>
    ),
  },
]

export function AppNav() {
  const pathname = usePathname()

  return (
    <nav className="border-b bg-background" aria-label="Main navigation">
      <div className="mx-auto flex h-14 max-w-screen-xl items-center gap-6 px-4 sm:px-6 md:px-8">
        <span className="text-sm font-semibold tracking-tight">Feynman</span>
        <div className="flex items-center gap-1">
          {NAV_LINKS.map((link) => {
            const isActive = pathname === link.href
            return (
              <Link
                key={link.href}
                href={link.href}
                className={cn(
                  'inline-flex items-center gap-2 rounded-md px-2.5 py-1.5 sm:px-3 text-sm font-medium transition-colors',
                  isActive
                    ? 'bg-muted text-foreground'
                    : 'text-muted-foreground hover:bg-muted hover:text-foreground'
                )}
                aria-current={isActive ? 'page' : undefined}
              >
                {link.icon}
                {/* Icons only below 640px so the bar fits a 375px phone without scrolling. */}
                <span className="sr-only sm:not-sr-only">{link.label}</span>
              </Link>
            )
          })}
        </div>
      </div>
    </nav>
  )
}

# Feynman Home Dashboard

A Progressive Web App (PWA) built with Next.js 14, React 18, TypeScript, and Tailwind CSS.

## Prerequisites

- Node.js 20.x LTS or later
- npm 10.x or later

## Getting Started

### Using Dev Container (Recommended)

1. Open this project in VS Code
2. When prompted, click "Reopen in Container" (or use Command Palette: "Dev Containers: Reopen in Container")
3. The container will automatically install dependencies and start the dev server
4. Open [http://localhost:3000](http://localhost:3000) in your browser

### Local Development

```bash
# Install dependencies
npm install

# Start development server with Turbopack
npm run dev
```

Open [http://localhost:3000](http://localhost:3000) to see the dashboard.

## Available Scripts

| Command               | Description                             |
| --------------------- | --------------------------------------- |
| `npm run dev`         | Start development server with Turbopack |
| `npm run build`       | Build for production                    |
| `npm start`           | Start production server                 |
| `npm run lint`        | Run ESLint                              |
| `npm run format`      | Format code with Prettier               |
| `npm test`            | Run unit tests with Vitest              |
| `npm run test:e2e`    | Run E2E tests with Playwright           |
| `npm run test:e2e:ui` | Run E2E tests with Playwright UI        |

## Project Structure

```
src/
├── app/
│   ├── layout.tsx       # Root layout
│   ├── page.tsx         # Home page
│   ├── globals.css      # Global styles
│   ├── manifest.ts      # PWA manifest
│   └── offline/         # Offline fallback page
├── components/
│   └── ui/              # shadcn/ui components
└── lib/
    └── utils.ts         # Utility functions

tests/
├── e2e/                 # Playwright E2E tests
└── unit/                # Vitest unit tests
```

## PWA Features

This app is installable as a Progressive Web App:

- **Desktop**: Click the install icon in your browser's address bar
- **iPhone**: Open in Safari, tap Share, then "Add to Home Screen"

## Mobile Testing

To test on your iPhone from your development machine:

1. Find your local IP address:

   ```bash
   # macOS
   ipconfig getifaddr en0

   # Linux
   hostname -I | awk '{print $1}'
   ```

2. Start the dev server (it binds to all interfaces by default)

3. On your iPhone, open Safari and navigate to `http://<your-ip>:3000`

## Tech Stack

- **Framework**: Next.js 14+ (App Router)
- **Language**: TypeScript 5.x
- **Styling**: Tailwind CSS 3.4+
- **Components**: shadcn/ui
- **Testing**: Vitest (unit), Playwright (E2E)
- **PWA**: @ducanh2912/next-pwa

## Environment Variables

Copy `.env.example` to `.env.local` and configure as needed:

```bash
cp .env.example .env.local
```

## Troubleshooting

### Port 3000 is already in use

```bash
# Find and kill the process
lsof -i :3000
kill -9 <PID>

# Or use a different port
npm run dev -- -p 3001
```

### PWA not updating

Clear the service worker cache:

1. Open DevTools → Application → Service Workers
2. Click "Unregister" on the service worker
3. Refresh the page

### TypeScript errors after installing new packages

```bash
# Restart the TypeScript server in VS Code
Cmd/Ctrl + Shift + P → "TypeScript: Restart TS Server"
```

## License

MIT

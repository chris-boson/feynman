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
4. Open [http://localhost:3034](http://localhost:3034) in your browser

### Local Development

```bash
# Install dependencies
npm install

# Start development server with Turbopack
npm run dev
```

Open [http://localhost:3034](http://localhost:3034) to see the dashboard.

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

## Using It on Your Phone

The dashboard runs on your computer, so that computer has to be on and awake.

### From anywhere (recommended)

[Tailscale](https://tailscale.com/download) gives your own devices a private HTTPS address for the dashboard.

1. Install Tailscale on the computer and the phone, and sign in to the same account on both.
2. Build and start the dashboard on the computer:

   ```bash
   npm run build
   npm start
   ```

3. In another terminal, share it with your own devices:

   ```bash
   tailscale serve --bg 3034
   ```

   The first run may ask you to turn on HTTPS for your network. The command then prints the address, such as `https://<computer>.<tailnet>.ts.net`. The setting survives reboots; `npm start` does not.

4. Open that address in Safari on the phone, tap Share, then "Add to Home Screen".

Run `tailscale serve reset` to stop sharing (it clears every Serve setting on that computer).

> **Keep it private.** The dashboard and its API have no login. Don't use `tailscale funnel`, router port forwarding, or another public tunnel.

### Same Wi-Fi only

Start the dashboard, find the computer's IP address (`ipconfig getifaddr en0` on macOS, `hostname -I` on Linux), and open `http://<your-ip>:3034` on the phone. Anyone on the same network can open it too.

This doesn't work from inside the dev container, because VS Code forwards the port to your computer only. Tailscale on the host does work.

### Solar data on the phone

Connect the inverter once, on the Integrations page. The computer running the dashboard has to be on the same network as the inverter, and it reconnects by itself after a restart.

Widgets and layout are saved separately in each browser, so the phone starts with an empty dashboard. Add the "Solar Overview" widget there; it finds the inverter by itself.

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

### Port 3034 is already in use

```bash
# Find and kill the process
lsof -i :3034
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

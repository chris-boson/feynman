import type { Link, NodeId, NowModel } from '@/lib/energy/now'
import { formatSignedW, formatW } from '@/lib/energy/format'

export interface NodeHealth {
  offline: boolean
  /** Shown instead of the node's caption while offline, e.g. "offline since 14:02". */
  offlineText?: string
}

interface Props {
  now: NowModel | null
  waterTempC: number | null
  health: Partial<Record<NodeId, NodeHealth>>
}

const W = 124
const H = 84
const CENTER: Record<NodeId, [number, number]> = {
  solar: [210, 44],
  grid: [64, 170],
  house: [210, 170],
  battery: [356, 170],
  rod: [140, 300],
  car: [280, 300],
}

// Paths are drawn from the first node to the second; a flow the other way runs the path reversed.
const PATHS: Record<string, { a: NodeId; b: NodeId; d: (rev: boolean) => string }> = {
  'solar-house': { a: 'solar', b: 'house', d: (r) => line([210, 86], [210, 128], r) },
  'solar-grid': { a: 'solar', b: 'grid', d: (r) => line([148, 68], [68, 128], r) },
  'solar-battery': { a: 'solar', b: 'battery', d: (r) => line([272, 68], [352, 128], r) },
  'grid-house': { a: 'grid', b: 'house', d: (r) => line([126, 170], [148, 170], r) },
  'battery-house': { a: 'battery', b: 'house', d: (r) => line([294, 170], [272, 170], r) },
  'grid-battery': {
    a: 'grid',
    b: 'battery',
    d: (r) => (r ? 'M356,212 Q210,266 64,212' : 'M64,212 Q210,266 356,212'),
  },
  'house-rod': { a: 'house', b: 'rod', d: (r) => line([186, 212], [158, 258], r) },
  'house-car': { a: 'house', b: 'car', d: (r) => line([234, 212], [262, 258], r) },
}

function line([x1, y1]: [number, number], [x2, y2]: [number, number], reverse: boolean) {
  return reverse ? `M${x2},${y2} L${x1},${y1}` : `M${x1},${y1} L${x2},${y2}`
}

const COLOR: Record<NodeId, string> = {
  solar: 'var(--energy-solar)',
  grid: 'var(--energy-grid)',
  battery: 'var(--energy-battery)',
  house: 'var(--energy-house)',
  rod: 'var(--energy-house)',
  car: 'var(--energy-house)',
}

// Square root so a 300 W trickle stays visible next to an 8 kW car.
const strokeWidth = (w: number) => Math.min(14, 2 + 12 * Math.sqrt(w / 10000))

function FlowLine({ link }: { link: Link }) {
  const key = PATHS[`${link.from}-${link.to}`] ? `${link.from}-${link.to}` : `${link.to}-${link.from}`
  const path = PATHS[key]
  if (!path) return null
  const color = COLOR[link.from]
  return (
    <path
      d={path.d(path.a !== link.from)}
      stroke={color}
      strokeWidth={strokeWidth(link.w)}
      fill="none"
      className={link.est ? 'flow-line flow-line-est' : 'flow-line'}
      data-testid={`flow-${link.from}-${link.to}`}
    >
      <title>{`${formatW(link.w)}${link.est ? ' (est.)' : ''}`}</title>
    </path>
  )
}

function Node({
  id,
  label,
  value,
  lines,
  health,
  warn,
}: {
  id: NodeId
  label: string
  value: string
  lines: string[]
  health?: NodeHealth
  warn?: string | null
}) {
  const [cx, cy] = CENTER[id]
  const x = cx - W / 2
  const y = cy - H / 2
  const offline = health?.offline ?? false
  const captions = offline ? [health?.offlineText ?? 'offline'] : lines
  return (
    <g opacity={offline ? 0.4 : 1} data-testid={`node-${id}`} data-offline={offline || undefined}>
      <rect x={x} y={y} width={W} height={H} rx={12} fill="white" stroke={offline ? '#94a3b8' : COLOR[id]} strokeWidth={2} />
      <text x={cx} y={y + 18} textAnchor="middle" className="fill-slate-500" fontSize={13.5} fontWeight={500}>
        {label}
      </text>
      <text x={cx} y={y + 46} textAnchor="middle" className="fill-slate-900" fontSize={26} fontWeight={650}>
        {offline ? '—' : value}
      </text>
      {captions.slice(0, 2).map((text, i) => (
        <text key={i} x={cx} y={y + 64 + i * 15} textAnchor="middle" className="fill-slate-500" fontSize={13.5}>
          {text}
        </text>
      ))}
      {warn && !offline && (
        <text x={cx} y={y + H + 16} textAnchor="middle" className="fill-amber-700" fontSize={13.5} fontWeight={600}>
          {warn}
        </text>
      )}
    </g>
  )
}

export function FlowDiagram({ now, waterTempC, health }: Props) {
  const n = now
  const gridCaption = n?.grid.direction === 'import' ? 'buying' : n?.grid.direction === 'export' ? 'feeding in' : 'idle'
  const batteryCaption =
    n?.battery.direction === 'charging'
      ? `${formatW(n.battery.w)} in`
      : n?.battery.direction === 'discharging'
        ? `${formatW(n.battery.w)} out`
        : 'idle'
  const showRest = n !== null && n.restW !== null && (n.car.charging || (n.rodW ?? 0) >= 100 || n.restW < 0)

  return (
    <svg viewBox="0 0 420 344" className="h-auto w-full" role="img" aria-label="Where power is going right now">
      <g>{n?.links.map((l) => <FlowLine key={`${l.from}-${l.to}`} link={l} />)}</g>
      <Node id="solar" label="Solar" value={formatW(n?.solarW)} lines={[]} health={health.solar} />
      <Node id="grid" label="Grid" value={formatW(n?.grid.w)} lines={[gridCaption]} health={health.grid} />
      <Node
        id="battery"
        label="Battery"
        value={n?.battery.soc === null || n?.battery.soc === undefined ? '—' : `${Math.round(n.battery.soc)} %`}
        lines={[
          n?.battery.kwhLeft === null || n?.battery.kwhLeft === undefined ? '' : `${n.battery.kwhLeft.toFixed(1)} kWh left`,
          batteryCaption,
        ].filter(Boolean)}
        health={health.battery}
      />
      <Node
        id="house"
        label="House"
        value={formatW(n?.homeW)}
        lines={showRest ? [`other ${formatSignedW(n?.restW)}`] : []}
        health={health.house}
        warn={n?.unaccountedW ? `${formatSignedW(n.unaccountedW)} unaccounted` : null}
      />
      <Node
        id="rod"
        label="Heating rod"
        value={formatW(n?.rodW)}
        lines={waterTempC === null ? [] : [`water ${Math.round(waterTempC)} °C`]}
        health={health.rod}
      />
      <Node
        id="car"
        label="Car"
        value={n?.car.charging ? formatW(n.car.w) : 'off'}
        lines={['est.']}
        health={health.car}
      />
    </svg>
  )
}

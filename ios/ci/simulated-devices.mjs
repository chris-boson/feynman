// Stands in for the inverter, heating rod and blinds hub on the build machine. It checks the login like the real
// inverter does, so a broken handshake fails here.
import { createDecipheriv, createHash, createHmac, pbkdf2Sync } from 'node:crypto'
import { createServer } from 'node:http'

const PASSWORD = process.env.FEYNMAN_PASSWORD ?? ''
const SALT = 'c2FsdHNhbHQ='
const ROUNDS = 29000
const TOKEN = 'dG9rZW4='
const hmac = (key, ...parts) => parts.reduce((h, p) => h.update(p), createHmac('sha256', key)).digest()

const logins = new Map()
const sessions = new Set()
let count = 0

const values = {
  Grid_P: -1330, Home_P: 1240, SoC: 78, WorkCapacity: 8760,
  Yield: 12400, EnergyPv1: 13800, EnergyPv2: 0, EnergyHome: 7200, EnergyHomePv: 4900, EnergyHomeBat: 1100,
  EnergyHomeGrid: 1200, EnergyChargePv: 4300, EnergyChargeGrid: 0, EnergyDischarge: 1200, Autarky: 83,
}

const blinds = [
  { id: 1, name: 'Front window', height: 0, angle: 0 },
  { id: 2, name: 'Corner window', height: 100, angle: 75 },
  { id: 3, name: 'Beside the door', height: 0, angle: 0, broken: true },
  { id: 4, name: 'Door', height: 60, angle: 0 },
].map((blind) => ({ ...blind, targetHeight: blind.height, targetAngle: blind.angle }))

setInterval(() => {
  for (const blind of blinds) {
    blind.height += Math.sign(blind.targetHeight - blind.height) * Math.min(20, Math.abs(blind.targetHeight - blind.height))
    blind.angle += Math.sign(blind.targetAngle - blind.angle) * Math.min(20, Math.abs(blind.targetAngle - blind.angle))
  }
}, 500).unref()

let reads = 0

function hub({ command, protocolVersion, source, destinations, actions }) {
  if (protocolVersion !== '1.0' || source !== 2) return 400
  if (command === 'getConfiguration') {
    return {
      destinations: blinds.map(({ id, name }) => ({
        id,
        animationType: 0,
        names: [name, '', '', ''],
        actions: [
          { id: 0, actionType: 0, actionDescription: 2, minValue: 0, maxValue: 100 },
          { id: 16, actionType: 6, actionDescription: 12 },
          { id: 6, actionType: 2, actionDescription: 3, minValue: -127, maxValue: 127 },
        ],
      })),
      rooms: [{ id: 1, name: 'Garden room', destinations: blinds.map(({ id }) => id), scenes: [] }],
      scenes: [],
    }
  }
  if (command === 'getStatus') {
    const blind = blinds.find(({ id }) => id === destinations[0])
    // The real hub refuses some reads like this too. Not at random, or now and then all of the app's attempts fail.
    if (blind.broken || ++reads % 3 === 0) return { errors: [0x50004] }
    const productData = [
      { actionId: 0, value: { percentage: blind.height } },
      { actionId: 6, value: { rotation: blind.angle } },
    ]
    return { details: [{ destinationId: blind.id, data: { drivingCause: 0, heartbeatError: false, blocking: false, productData } }] }
  }
  for (const { destinationId, actionId, parameters } of actions) {
    const blind = blinds.find(({ id }) => id === destinationId)
    // A hub also accepts moves that never reach the blind.
    if (destinationId === Number(process.env.FEYNMAN_STUCK_BLIND)) continue
    if (actionId === 0) blind.targetHeight = parameters.percentage
    if (actionId === 6) blind.targetAngle = parameters.rotation
    if (actionId === 16) Object.assign(blind, { targetHeight: blind.height, targetAngle: blind.angle })
  }
  return { status: 0 }
}

function read(module, id) {
  if (id === 'P') return module.endsWith('pv1') ? 4270 : module.endsWith('battery') ? -1700 : 0
  return values[id.replace(/^Statistic:|:Day$/g, '')]
}

// Sixty days of five-minute rows with sun, an evening battery and some nights of car charging.
const LOG_START = Date.now() / 1000 - 60 * 86400
const berlinOffset = (seconds) => {
  const parts = new Date(seconds * 1000).toLocaleString('en-US', { timeZone: 'Europe/Berlin', timeZoneName: 'longOffset' })
  return Number(/GMT\+(\d+)/.exec(parts)[1]) * 3600
}

function logdata({ begin, end }) {
  const from = Date.parse(`${begin}T00:00:00Z`) / 1000
  const to = Date.parse(`${end}T00:00:00Z`) / 1000 + 86400
  const columns = ['Zeit', 'DC1 P', 'DC2 P', 'DC3 P', 'SOC H', 'HC1 P', 'HC2 P', 'HC3 P', 'AC1 P', 'AC2 P', 'AC3 P', 'SH1 P']
  const lines = ['Wechselrichter Logdaten', '', columns.join('\t')]
  for (let t = from - berlinOffset(from) + 7; t < to - berlinOffset(to); t += 300) {
    if (t < LOG_START || t > Date.now() / 1000) continue
    const local = t + berlinOffset(t)
    const day = Math.floor(local / 86400)
    const hour = (local % 86400) / 3600
    const sun = Math.max(0, Math.sin(((hour - 7) / 11) * Math.PI)) * (hour > 7 && hour < 18 ? 1 : 0)
    const solar = Math.round(sun * (2500 + 1100 * (day % 5)))
    const rod = hour >= 9 && hour < 12 ? Math.min(1200, Math.round(solar * 0.7)) : 0
    const house = rod + (day % 4 === 0 && hour > 1 && hour < 4 ? 8600 : Math.round(450 + 500 * Math.max(0, Math.sin(((hour - 5) / 19) * Math.PI))))
    const direct = Math.min(solar, house)
    const battery = hour >= 18 ? Math.min(house, 600 + 40 * (day % 6)) : 0
    const charge = hour < 14 ? Math.min(1800, solar - direct) : 0
    const percent = hour < 8 ? 5 : hour < 14 ? Math.round(5 + ((hour - 8) / 6) * 95) : hour < 18 ? 100 : Math.round(100 - ((hour - 18) / 6) * 95)
    lines.push([t, solar, '-', battery - charge, percent, battery, direct, house - direct - battery, solar - charge + battery, 0, 0, house].join('\t'))
  }
  return lines.join('\n')
}

// The hub's weather table. Like the real one, it counts from 2000 on the wall clock and disguises all but the values.
function weather(raw) {
  const disguise = (data) => Buffer.from(data.map((byte, index) => byte ^ (((index % 1024) * 7 + 3) % 256)))
  const { action, parameters } = JSON.parse(disguise(raw).toString())
  const [step, count] = { sensorValueExportCurrent: [60, 1], sensorValueExportWeekly: [60, 10080], sensorValueExportMonthly: [3600, 8784] }[action] ?? []
  if (!step || parameters.eui !== 42 || parameters.sensorId !== 255) {
    console.log('REFUSED', action)
    return disguise(Buffer.from('{"status":1}'))
  }
  const now = Math.floor(Date.now() / 1000)
  return Buffer.concat(Array.from({ length: count }, (_, index) => {
    const time = now - (count - 1 - index) * step
    const wall = time + berlinOffset(time)
    const hour = (wall % 86400) / 3600
    const sun = Math.max(0, Math.sin(((hour - 7) / 11) * Math.PI)) * (hour > 7 && hour < 18 ? 1 : 0)
    const row = Buffer.alloc(37, 0xff)
    row.writeUInt32LE(wall - 946684800, 0)
    row[4] = Math.round(4 + 6 * sun + 3 * Math.sin(time / 1900))
    row[5] = Math.round(sun * 160)
    row[11] = Math.floor(wall / 86400) % 3 === 0 && hour > 14 && hour < 16 ? 1 : 0
    row[12] = Math.round((40 + 4 + 9 * sun) * 2)
    row[36] = 0
    return row
  }))
}

function handle(path, body, session) {
  switch (path) {
    case '/commonCommand':
      return hub(body)
    case '/air-data/latest':
      return { timestamp: new Date().toISOString(), score: 84, dew_point: 9.1, temp: 21.6, humid: 44.8, co2: 1180, voc: 150, pm25: 4 }
    case '/data.jsn':
      return { device: 'AC ELWA-E', power: 600, temp1: 595 }
    case '/api/v1/auth/start': {
      const id = `t${++count}`
      const nonce = `${body.nonce}c2VydmVy`
      const clientKey = hmac(pbkdf2Sync(PASSWORD, Buffer.from(SALT, 'base64'), ROUNDS, 32, 'sha256'), 'Client Key')
      const storedKey = createHash('sha256').update(clientKey).digest()
      const message = `n=${body.username},r=${body.nonce},r=${nonce},s=${SALT},i=${ROUNDS},c=biws,r=${nonce}`
      logins.set(id, { clientKey, storedKey, message })
      return { nonce, transactionId: id, salt: SALT, rounds: ROUNDS }
    }
    case '/api/v1/auth/finish': {
      const { clientKey, storedKey, message } = logins.get(body.transactionId)
      const signature = hmac(storedKey, message)
      const expected = Buffer.from(clientKey.map((b, i) => b ^ signature[i])).toString('base64')
      return body.proof === expected ? { token: TOKEN, signature: '' } : 401
    }
    case '/api/v1/auth/create_session': {
      const { clientKey, storedKey, message } = logins.get(body.transactionId)
      const key = hmac(storedKey, 'Session Key', message, clientKey)
      const decipher = createDecipheriv('aes-256-gcm', key, Buffer.from(body.iv, 'base64'))
      decipher.setAuthTag(Buffer.from(body.tag, 'base64'))
      const token = decipher.update(body.payload, 'base64', 'utf8') + decipher.final('utf8')
      if (token !== TOKEN) return 401
      sessions.add(body.transactionId)
      return { sessionId: body.transactionId }
    }
    case '/api/v1/processdata':
      if (!sessions.has(session)) return 401
      return body.map(({ moduleid, processdataids }) => ({
        moduleid,
        processdata: processdataids.map((id) => ({ id, value: read(moduleid, id) })),
      }))
    case '/api/v1/logdata/download':
      return sessions.has(session) ? logdata(body) : 401
    case '/api/v1/auth/logout':
      sessions.delete(session)
      return {}
    default:
      return 404
  }
}

createServer(async (request, response) => {
  const chunks = []
  for await (const chunk of request) chunks.push(chunk)
  const raw = Buffer.concat(chunks)
  if (request.url === '/postMessage') {
    const answer = weather(raw)
    console.log('POST /postMessage', answer.length)
    return response.writeHead(200, { 'Content-Type': 'application/octet-stream' }).end(answer)
  }
  const text = raw.toString()
  let result
  try {
    result = handle(request.url, text ? JSON.parse(text) : {}, request.headers.authorization?.replace('Session ', ''))
  } catch (error) {
    console.error(error)
    result = 400
  }
  const status = typeof result === 'number' ? result : 200
  console.log(request.method, request.url, status)
  response.writeHead(status, { 'Content-Type': 'application/json' }).end(status === 200 ? (typeof result === 'string' ? result : JSON.stringify(result)) : '')
}).listen(8099)

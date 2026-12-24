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
    // The real hub refuses some reads like this too.
    if (blind.broken || Math.random() < 0.3) return { errors: [0x50004] }
    const productData = [
      { actionId: 0, value: { percentage: blind.height } },
      { actionId: 6, value: { rotation: blind.angle } },
    ]
    return { details: [{ destinationId: blind.id, data: { drivingCause: 0, heartbeatError: false, blocking: false, productData } }] }
  }
  for (const { destinationId, actionId, parameters } of actions) {
    const blind = blinds.find(({ id }) => id === destinationId)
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

function handle(path, body, session) {
  switch (path) {
    case '/commonCommand':
      return hub(body)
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
    case '/api/v1/auth/logout':
      sessions.delete(session)
      return {}
    default:
      return 404
  }
}

createServer(async (request, response) => {
  let text = ''
  for await (const chunk of request) text += chunk
  let result
  try {
    result = handle(request.url, text ? JSON.parse(text) : {}, request.headers.authorization?.replace('Session ', ''))
  } catch (error) {
    console.error(error)
    result = 400
  }
  const status = typeof result === 'number' ? result : 200
  console.log(request.method, request.url, status)
  response.writeHead(status, { 'Content-Type': 'application/json' }).end(status === 200 ? JSON.stringify(result) : '')
}).listen(8099)

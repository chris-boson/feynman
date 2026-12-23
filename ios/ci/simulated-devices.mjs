// Stands in for the inverter and heating rod on the build machine. It checks the login like the real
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

function read(module, id) {
  if (id === 'P') return module.endsWith('pv1') ? 4270 : module.endsWith('battery') ? -1700 : 0
  return values[id.replace(/^Statistic:|:Day$/g, '')]
}

function handle(path, body, session) {
  switch (path) {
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

// Stands in for the LTE router. It decrypts and checks a login like the real one, lets only one visitor in at a time and
// refuses everything that would change a setting.
import { constants, createCipheriv, createDecipheriv, createHash, generateKeyPairSync, privateDecrypt } from 'node:crypto'
import { createServer } from 'node:http'

const PASSWORD = process.env.FEYNMAN_PASSWORD ?? ''
const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 512 })
const nn = Buffer.from(publicKey.export({ format: 'jwk' }).n, 'base64url').toString('hex')
const identity = createHash('md5').update(`admin${PASSWORD}`).digest('hex')
const TOKEN = 'simulated'
let sequence = 0
let visitor
let wrong = 0

const objects = {
  IGD_DEV_INFO: [{ modelName: 'TL-MR100' }],
  WAN_LTE_LINK_CFG: [{ connectStatus: 4, networkType: 3 }],
  WAN_LTE_INTF_CFG: [{ totalStatistics: '48300000000.0000' }],
  LTE_NET_STATUS: [{ sigLevel: 3, rfInfoRsrp: -94, rfInfoRsrq: -11 }],
  LAN_HOST_ENTRY: [
    { IPAddress: '192.0.2.10', MACAddress: '00:00:5E:00:53:01', hostName: 'tablet' },
    { IPAddress: '192.0.2.11', MACAddress: '00:00:5E:00:53:02', hostName: 'laptop' },
    { IPAddress: '192.0.2.20', MACAddress: '00:00:5E:00:53:03', hostName: 'inverter' },
    { IPAddress: '192.0.2.21', MACAddress: '00:00:5E:00:53:03', hostName: 'heating-rod' },
  ],
  STAT_CFG: [{ enable: 1 }],
  STAT_ENTRY: [
    { macAddress: '00:00:5E:00:53:01', totalBytesRx: 31200000000, totalBytesTx: 1900000000 },
    { macAddress: '00:00:5E:00:53:02', totalBytesRx: 9800000000, totalBytesTx: 2400000000 },
    { macAddress: '00:00:5E:00:53:03', totalBytesRx: 84000000, totalBytesTx: 410000000 },
    { macAddress: '00:00:5E:00:53:04', totalBytesRx: 1200000, totalBytesTx: 300000 },
  ],
}

// So that a second visit finds more data used.
function use() {
  objects.WAN_LTE_INTF_CFG[0].totalStatistics = `${parseInt(objects.WAN_LTE_INTF_CFG[0].totalStatistics) + 900000000}.0000`
  objects.STAT_ENTRY[0].totalBytesRx += 700000000
  objects.STAT_ENTRY[1].totalBytesRx += 150000000
}

function readSign(hex) {
  let text = ''
  for (let at = 0; at < hex.length; at += nn.length) {
    const plain = privateDecrypt({ key: privateKey, padding: constants.RSA_NO_PADDING }, Buffer.from(hex.slice(at, at + nn.length), 'hex'))
    text += plain.toString().replace(/\0+$/, '')
  }
  return Object.fromEntries(text.split('&').map((part) => [part.slice(0, part.indexOf('=')), part.slice(part.indexOf('=') + 1)]))
}

function open({ key, iv }, data) {
  const decipher = createDecipheriv('aes-128-cbc', key, iv)
  return decipher.update(data, 'base64', 'utf8') + decipher.final('utf8')
}

function seal({ key, iv }, text) {
  const cipher = createCipheriv('aes-128-cbc', key, iv)
  return Buffer.concat([cipher.update(text), cipher.final()]).toString('base64')
}

function login(query) {
  const sign = readSign(query.get('sign'))
  const session = { key: sign.key, iv: sign.iv }
  const plain = open(session, query.get('data'))
  if (Number(sign.s) !== sequence + query.get('data').length) return '$.ret=71234;'
  if (sign.h !== identity || plain !== `admin\n${PASSWORD}`) return `$.ret=71233;\nvar currAuthTimes=${++wrong};\nvar currForbidTime=0;`
  wrong = 0
  if (visitor) console.log('THREW SOMEONE OUT')
  visitor = session
  console.log('signed in')
  use()
  return '$.ret=0;'
}

function ask(body, token) {
  const fields = Object.fromEntries(body.split('\r\n').filter(Boolean).map((line) => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]))
  if (!visitor || token !== TOKEN) return 403
  if (readSign(fields.sign).h !== identity) return 403
  const [kinds, ...lines] = open(visitor, fields.data).split('\r\n')
  const session = visitor
  let answer = ''
  for (const [index, kind] of kinds.split('&').entries()) {
    const start = lines.findIndex((line) => line.startsWith('[') && line.includes(`]${index},`))
    const object = /^\[([^#]+)#/.exec(lines[start])[1]
    if (kind === '8' && object === '/cgi/logout') {
      visitor = undefined
      console.log('signed out')
      answer += '[cgi]0\n$.ret=0;\n'
    } else if (kind !== '1' && kind !== '5') {
      console.log('REFUSED', kind, object)
      return 403
    } else {
      for (const [number, entry] of (objects[object] ?? []).entries()) {
        answer += `[${number + 1},0,0,0,0,0]${index}\n` + Object.entries(entry).map(([name, value]) => `${name}=${value}\n`).join('')
      }
    }
  }
  return seal(session, `${answer}[error]0\n`)
}

createServer(async (request, response) => {
  let body = ''
  for await (const chunk of request) body += chunk
  const url = new URL(request.url, 'http://router')
  let result = 404
  try {
    if (!request.headers.referer) result = 403
    else if (url.pathname === '/cgi/getBusy') result = `var isLogined=${visitor ? 1 : 0};\nvar isBusy=0;\n$.ret=0;`
    else if (url.pathname === '/cgi/getParm') {
      sequence = Math.floor(Math.random() * 1e9)
      result = `var ee="010001";\nvar nn="${nn}";\nvar seq="${sequence}";\n$.ret=0;`
    } else if (url.pathname === '/cgi/login') result = login(url.searchParams)
    else if (url.pathname === '/') result = visitor ? `<script>var token="${TOKEN}";</script>` : `<script>var currAuthTimes=${wrong};</script>`
    else if (url.pathname === '/cgi_gdpr') result = ask(body, request.headers.tokenid)
  } catch (error) {
    console.error(error.message)
    result = 400
  }
  console.log(request.method, url.pathname, typeof result === 'number' ? result : 200)
  response.writeHead(typeof result === 'number' ? result : 200, { 'Content-Type': 'text/plain' }).end(typeof result === 'number' ? '' : result)
}).listen(8098)

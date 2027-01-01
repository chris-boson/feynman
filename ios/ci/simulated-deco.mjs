// Three made-up Deco access points behind one address, to try the list of connected devices without a real one.
// Usage: node ios/ci/simulated-deco.mjs [port]. The password is "simulated". POST /owner plays the owner's sign-in.
import { execFileSync } from 'node:child_process'
import { constants, createCipheriv, createDecipheriv, createHash, generateKeyPairSync, privateDecrypt } from 'node:crypto'
import { mkdtempSync, readFileSync } from 'node:fs'
import { createServer } from 'node:https'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const PORT = Number(process.argv[2] ?? 8097)
const PASSWORD = 'simulated'
const identity = createHash('md5').update(`admin${PASSWORD}`).digest('hex')
const passwordKey = makeKey(1024)
const signKey = makeKey(512)
const sequence = 123456789
let visitor
let left = 10

const points = [
  { mac: '00-00-5E-00-53-A1', nickname: 'living_room', role: 'master', group_status: 'connected', device_ip: '127.0.0.1' },
  { mac: '00-00-5E-00-53-A2', custom_nickname: wrap('Büro'), role: 'slave', group_status: 'connected', device_ip: '127.0.0.1' },
  { mac: '00-00-5E-00-53-A3', nickname: 'garage', role: 'slave', group_status: 'disconnected', device_ip: '127.0.0.1' },
]
const clients = [
  { at: 0, mac: '00-00-5E-00-53-01', name: 'Television', connection_type: 'band5', down: 2100, up: 40 },
  { at: 0, mac: '00-00-5E-00-53-02', name: 'Tablet', connection_type: 'band6', down: 120, up: 240 },
  { at: 0, mac: '00-00-5E-00-53-03', name: 'Console', connection_type: 'band2_4', down: 0, up: 0 },
  { at: 1, mac: '00-00-5E-00-53-04', name: 'Laptop with a rather long name for one line', connection_type: 'band5', down: 14500, up: 1200 },
  { at: 1, mac: '00-00-5E-00-53-05', name: 'Printer', wire_type: 'wired', down: 0, up: 0 },
  { at: 1, mac: '00-00-5E-00-53-06', name: 'Visitor', connection_type: 'band5', interface: 'guest', down: 30, up: 5 },
]

function wrap(name) {
  return Buffer.from(name).toString('base64')
}

function makeKey(modulusLength) {
  const { privateKey } = generateKeyPairSync('rsa', { modulusLength })
  const { n } = privateKey.export({ format: 'jwk' })
  return { privateKey, public: [Buffer.from(n, 'base64url').toString('hex').toUpperCase(), '010001'], size: modulusLength / 4 }
}

function readRSA({ privateKey, size }, hex) {
  let text = ''
  for (let at = 0; at < hex.length; at += size) {
    const plain = privateDecrypt({ key: privateKey, padding: constants.RSA_NO_PADDING }, Buffer.from(hex.slice(at, at + size), 'hex'))
    const end = plain.indexOf(0, 2)
    if (plain[0] !== 0 || plain[1] !== 2 || end < 10) throw new Error('wrong padding')
    text += plain.subarray(end + 1).toString()
  }
  return text
}

function open({ key, iv }, data) {
  const decipher = createDecipheriv('aes-128-cbc', key, iv)
  return JSON.parse(decipher.update(data, 'base64', 'utf8') + decipher.final('utf8'))
}

function seal({ key, iv }, answer) {
  const cipher = createCipheriv('aes-128-cbc', key, iv)
  return { error_code: 0, data: Buffer.concat([cipher.update(JSON.stringify(answer)), cipher.final()]).toString('base64') }
}

function login(session, { params }) {
  if (readRSA(passwordKey, params.password) !== PASSWORD || session.hash !== identity) {
    left -= 1
    return { error_code: -5002, result: { attemptsAllowed: left } }
  }
  visitor = { ...session, token: Math.random().toString(16).slice(2) }
  console.log('signed in')
  return { error_code: 0, result: { stok: visitor.token } }
}

function answer(form, { operation, params }) {
  if (form === 'logout') {
    visitor = undefined
    console.log('signed out')
    return { error_code: 0 }
  }
  if (operation !== 'read') {
    console.log('REFUSED', operation, form)
    return { error_code: -1 }
  }
  if (form === 'device_list') return { error_code: 0, result: { device_list: points } }
  const list = clients
    .filter(({ at }) => params.device_mac === 'default' || points[at].mac === params.device_mac)
    .map(({ at, name, down, up, ...rest }) => ({
      interface: 'main', ...rest, online: true, name: wrap(name),
      down_speed: Math.round(down * (0.7 + Math.random() * 0.6)), up_speed: Math.round(up * (0.7 + Math.random() * 0.6)),
    }))
  return { error_code: 0, result: { client_list: list } }
}

const directory = mkdtempSync(join(tmpdir(), 'deco-'))
const [key, cert] = ['key.pem', 'cert.pem'].map((name) => join(directory, name))
execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-subj', '/CN=deco', '-keyout', key, '-out', cert], { stdio: 'ignore' })

createServer({ key: readFileSync(key), cert: readFileSync(cert) }, async (request, response) => {
  let body = ''
  for await (const chunk of request) body += chunk
  const url = new URL(request.url, 'https://deco')
  const form = url.searchParams.get('form')
  let status = 200
  let result
  try {
    if (url.pathname === '/owner') {
      visitor = undefined
      result = {}
    } else if (form === 'keys') result = { error_code: 0, result: { username: '', password: passwordKey.public } }
    else if (form === 'auth') result = { error_code: 0, result: { key: signKey.public, seq: sequence } }
    else {
      const fields = new URLSearchParams(body)
      const sign = Object.fromEntries(readRSA(signKey, fields.get('sign')).split('&').map((part) => part.split('=')))
      if (Number(sign.s) !== sequence + fields.get('data').length) throw new Error('wrong length')
      const session = { key: sign.k, iv: sign.i, hash: sign.h }
      const question = open(session, fields.get('data'))
      if (form === 'login') result = seal(session, login(session, question))
      else if (!visitor || !url.pathname.includes(`;stok=${visitor.token}/admin/`) || sign.k !== visitor.key) status = 403
      else result = seal(session, answer(form, question))
    }
  } catch (error) {
    console.log('FAILED', form, error.message)
    status = 500
  }
  // Real ones take their time.
  if (form === 'client_list') await new Promise((done) => setTimeout(done, 1500))
  response.writeHead(status, { 'Content-Type': 'text/plain' }).end(result ? JSON.stringify(result) : '')
}).listen(PORT, () => console.log(`A simulated Deco at https://127.0.0.1:${PORT}`))

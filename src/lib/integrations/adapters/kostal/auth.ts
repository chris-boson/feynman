import { createHash, createHmac, pbkdf2Sync, randomBytes, createCipheriv } from 'crypto'
import { ErrorCode, IntegrationError } from '../../types'

interface AuthStartResponse {
  nonce: string
  transactionId: string
  salt: string
  rounds: number
}

interface AuthFinishResponse {
  token: string
  signature: string
}

interface CreateSessionResponse {
  sessionId: string
}

const REQUEST_TIMEOUT_MS = 15000

async function postJson(url: string, body: unknown): Promise<unknown> {
  let response: Response
  try {
    response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    })
  } catch (err) {
    throw new IntegrationError(
      ErrorCode.CONNECTION_FAILED,
      'Could not reach inverter',
      { recoverable: true, cause: err }
    )
  }

  if (response.status === 401) {
    throw new IntegrationError(
      ErrorCode.UNAUTHORIZED,
      'Authentication rejected by inverter',
      { recoverable: true }
    )
  }

  if (!response.ok) {
    throw new IntegrationError(
      ErrorCode.CONNECTION_FAILED,
      `Inverter returned HTTP ${response.status}`,
      { recoverable: true }
    )
  }

  return response.json()
}

export async function createKostalSession(host: string, password: string): Promise<string> {
  const username = 'user'
  const clientNonce = randomBytes(12).toString('base64')
  const baseUrl = `http://${host}/api/v1`

  // Step 1: auth/start
  const startResp = (await postJson(`${baseUrl}/auth/start`, {
    username,
    nonce: clientNonce,
  })) as AuthStartResponse

  const { nonce: serverNonce, transactionId, salt, rounds } = startResp

  // Step 2: Derive keys via PBKDF2-SHA256
  const saltBytes = Buffer.from(salt, 'base64')
  const saltedPassword = pbkdf2Sync(password, saltBytes, rounds, 32, 'sha256')

  const clientKey = createHmac('sha256', saltedPassword).update('Client Key').digest()
  const storedKeyHash = createHash('sha256').update(clientKey).digest()

  // Build SCRAM auth_msg
  const clientFirstBare = `n=${username},r=${clientNonce}`
  const serverFirst = `r=${serverNonce},s=${salt},i=${rounds}`
  const clientFinalWithoutProof = `c=biws,r=${serverNonce}`
  const authMsg = `${clientFirstBare},${serverFirst},${clientFinalWithoutProof}`

  // Compute clientProof
  const clientSignature = createHmac('sha256', storedKeyHash).update(authMsg).digest()
  const clientProof = Buffer.from(
    clientKey.map((byte, i) => byte ^ clientSignature[i])
  )

  // Step 3: auth/finish
  const finishResp = (await postJson(`${baseUrl}/auth/finish`, {
    transactionId,
    proof: clientProof.toString('base64'),
  })) as AuthFinishResponse

  // pykoplenti encrypts the token string (base64) as UTF-8, not the decoded bytes
  const tokenBytes = Buffer.from(finishResp.token, 'utf8')

  // Step 4: Derive protocol key: HMAC-SHA256(stored_key, "Session Key" || authMsg || client_key)
  // stored_key = sha256(client_key); client_key appended as raw bytes (matches pykoplenti)
  const protocolKey = createHmac('sha256', storedKeyHash)
    .update('Session Key')
    .update(authMsg)
    .update(clientKey)
    .digest()

  // Step 5: AES-256-GCM encrypt token
  const iv = randomBytes(16)
  const cipher = createCipheriv('aes-256-gcm', protocolKey, iv)
  const encrypted = Buffer.concat([cipher.update(tokenBytes), cipher.final()])
  const tag = cipher.getAuthTag()

  // Step 6: create_session
  const sessionResp = (await postJson(`${baseUrl}/auth/create_session`, {
    iv: iv.toString('base64'),
    tag: tag.toString('base64'),
    transactionId,
    payload: encrypted.toString('base64'),
  })) as CreateSessionResponse

  return sessionResp.sessionId
}

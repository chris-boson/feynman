import { readFileSync, writeFileSync, existsSync, mkdirSync } from 'fs'
import { dirname } from 'path'
import { createCipheriv, createDecipheriv, randomBytes, scryptSync } from 'crypto'
import { IntegrationInstance, ErrorCode, IntegrationError } from './types'

/**
 * Stored integration configuration format.
 * Sensitive fields are encrypted at rest.
 */
interface StoredConfig {
  id: string
  adapterId: string
  displayName: string
  config: Record<string, unknown>
  wasConnected: boolean
  createdAt: string
  updatedAt: string
}

interface StorageData {
  version: number
  configs: StoredConfig[]
}

const ENCRYPTION_ALGORITHM = 'aes-256-gcm'
const KEY_LENGTH = 32
const IV_LENGTH = 16
const STORAGE_VERSION = 1

// Turbopack traces fs reads and prints a TP1004 warning on every request when a path has no
// constant part. Reads therefore take the path without its extension and append a literal `.json`.
function fileExists(stem: string): boolean {
  return existsSync(`${stem}.json`)
}

function readText(stem: string): string {
  return readFileSync(`${stem}.json`, 'utf8')
}

function writeText(stem: string, text: string): void {
  const path = `${stem}.json`
  mkdirSync(dirname(path), { recursive: true })
  writeFileSync(path, text, 'utf8')
}

/**
 * Handles persistent storage of integration configurations.
 *
 * T047: save(), load(), delete() methods
 * T048: Encryption for sensitive config fields
 * T049: Storage file path via environment variable
 */
class IntegrationStorageClass {
  private encryptionKey: Buffer | null = null

  /**
   * Get the storage file path.
   * T049: Configurable via INTEGRATION_STORAGE_PATH environment variable.
   */
  private getStorageStem(): string {
    const path = process.env.INTEGRATION_STORAGE_PATH || './.data/integrations.json'
    return path.replace(/\.json$/, '')
  }

  /**
   * Get or derive the encryption key.
   * Uses INTEGRATION_ENCRYPTION_KEY environment variable or derives from a default.
   */
  private getEncryptionKey(): Buffer {
    if (this.encryptionKey) {
      return this.encryptionKey
    }

    const keySource = process.env.INTEGRATION_ENCRYPTION_KEY || 'feynman-default-key'
    // Derive a 32-byte key using scrypt
    this.encryptionKey = scryptSync(keySource, 'feynman-salt', KEY_LENGTH)
    return this.encryptionKey
  }

  /**
   * T048: Encrypt a string value.
   */
  private encrypt(value: string): string {
    const key = this.getEncryptionKey()
    const iv = randomBytes(IV_LENGTH)
    const cipher = createCipheriv(ENCRYPTION_ALGORITHM, key, iv)

    let encrypted = cipher.update(value, 'utf8', 'hex')
    encrypted += cipher.final('hex')
    const authTag = cipher.getAuthTag()

    // Format: iv:authTag:encrypted
    return `${iv.toString('hex')}:${authTag.toString('hex')}:${encrypted}`
  }

  /**
   * T048: Decrypt an encrypted string value.
   */
  private decrypt(encryptedValue: string): string {
    const key = this.getEncryptionKey()
    const parts = encryptedValue.split(':')

    if (parts.length !== 3) {
      throw new IntegrationError(
        ErrorCode.INTERNAL_ERROR,
        'Invalid encrypted value format',
        { recoverable: false }
      )
    }

    const [ivHex, authTagHex, encrypted] = parts
    const iv = Buffer.from(ivHex, 'hex')
    const authTag = Buffer.from(authTagHex, 'hex')

    const decipher = createDecipheriv(ENCRYPTION_ALGORITHM, key, iv)
    decipher.setAuthTag(authTag)

    let decrypted = decipher.update(encrypted, 'hex', 'utf8')
    decrypted += decipher.final('utf8')

    return decrypted
  }

  /**
   * T048: Encrypt sensitive fields in configuration.
   */
  private encryptConfig(
    config: Record<string, unknown>,
    sensitiveFields: Set<string>
  ): Record<string, unknown> {
    const encrypted: Record<string, unknown> = {}

    for (const [key, value] of Object.entries(config)) {
      if (sensitiveFields.has(key) && typeof value === 'string') {
        encrypted[key] = { __encrypted: this.encrypt(value) }
      } else {
        encrypted[key] = value
      }
    }

    return encrypted
  }

  /**
   * T048: Decrypt sensitive fields in configuration.
   */
  private decryptConfig(config: Record<string, unknown>): Record<string, unknown> {
    const decrypted: Record<string, unknown> = {}

    for (const [key, value] of Object.entries(config)) {
      if (
        typeof value === 'object' &&
        value !== null &&
        '__encrypted' in value &&
        typeof (value as { __encrypted: string }).__encrypted === 'string'
      ) {
        decrypted[key] = this.decrypt((value as { __encrypted: string }).__encrypted)
      } else {
        decrypted[key] = value
      }
    }

    return decrypted
  }

  /**
   * Load all stored configurations.
   */
  private loadStorage(): StorageData {
    const stem = this.getStorageStem()

    if (!fileExists(stem)) {
      return { version: STORAGE_VERSION, configs: [] }
    }

    try {
      const data = readText(stem)
      return JSON.parse(data) as StorageData
    } catch (error) {
      console.error('Failed to load storage:', error)
      return { version: STORAGE_VERSION, configs: [] }
    }
  }

  /**
   * Save storage data to file.
   */
  private saveStorage(data: StorageData): void {
    writeText(this.getStorageStem(), JSON.stringify(data, null, 2))
  }

  /**
   * T047: Save an integration configuration.
   */
  save(
    instance: IntegrationInstance,
    fullConfig: Record<string, unknown>,
    sensitiveFields: Set<string>
  ): void {
    const storage = this.loadStorage()

    const storedConfig: StoredConfig = {
      id: instance.id,
      adapterId: instance.adapterId,
      displayName: instance.displayName,
      config: this.encryptConfig(fullConfig, sensitiveFields),
      wasConnected: instance.status === 'connected',
      createdAt: instance.createdAt.toISOString(),
      updatedAt: instance.updatedAt.toISOString(),
    }

    const existingIndex = storage.configs.findIndex((c) => c.id === instance.id)
    if (existingIndex >= 0) {
      storage.configs[existingIndex] = storedConfig
    } else {
      storage.configs.push(storedConfig)
    }

    this.saveStorage(storage)
  }

  /**
   * T047: Load a single integration configuration.
   */
  load(id: string): { config: Record<string, unknown>; wasConnected: boolean } | null {
    const storage = this.loadStorage()
    const stored = storage.configs.find((c) => c.id === id)

    if (!stored) {
      return null
    }

    return {
      config: this.decryptConfig(stored.config),
      wasConnected: stored.wasConnected,
    }
  }

  /**
   * T051: Load all stored configurations for framework initialization.
   */
  loadAll(): Array<{
    id: string
    adapterId: string
    displayName: string
    config: Record<string, unknown>
    wasConnected: boolean
    createdAt: Date
    updatedAt: Date
  }> {
    const storage = this.loadStorage()

    return storage.configs.map((stored) => ({
      id: stored.id,
      adapterId: stored.adapterId,
      displayName: stored.displayName,
      config: this.decryptConfig(stored.config),
      wasConnected: stored.wasConnected,
      createdAt: new Date(stored.createdAt),
      updatedAt: new Date(stored.updatedAt),
    }))
  }

  /**
   * T047: Delete an integration configuration.
   */
  delete(id: string): void {
    const storage = this.loadStorage()
    storage.configs = storage.configs.filter((c) => c.id !== id)
    this.saveStorage(storage)
  }

  /**
   * Clear all stored configurations.
   * Primarily for testing.
   */
  clear(): void {
    const stem = this.getStorageStem()
    if (fileExists(stem)) {
      writeText(stem, JSON.stringify({ version: STORAGE_VERSION, configs: [] }, null, 2))
    }
  }

  /**
   * Check if storage file exists.
   */
  exists(): boolean {
    return fileExists(this.getStorageStem())
  }
}

/**
 * Singleton storage instance.
 */
export const IntegrationStorage = new IntegrationStorageClass()

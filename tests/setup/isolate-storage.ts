import { mkdtempSync, rmSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { afterAll } from 'vitest'

// Tests must never touch the owner's real .data directory; each worker gets its own throwaway directory.
const dir = mkdtempSync(join(tmpdir(), 'feynman-test-storage-'))
process.env.INTEGRATION_STORAGE_PATH = join(dir, 'integrations.json')
process.env.ENERGY_HISTORY_CACHE_DIR = join(dir, 'history')

afterAll(() => {
  rmSync(dir, { recursive: true, force: true })
})

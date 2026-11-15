import { mkdtempSync, rmSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { afterAll } from 'vitest'

// Tests must never touch the owner's real .data directory; each worker gets its own throwaway directory.
const dir = mkdtempSync(join(tmpdir(), 'feynman-test-storage-'))
// Never let a test pick up the real feynman.config.json with the house's device hosts.
process.env.FEYNMAN_CONFIG = join(dir, 'feynman.config.json')
process.env.ENERGY_HISTORY_CACHE_DIR = join(dir, 'history')

afterAll(() => {
  rmSync(dir, { recursive: true, force: true })
})

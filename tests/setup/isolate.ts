import { mkdtempSync, rmSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { afterAll } from 'vitest'

// Tests must never touch the owner's real .data directory; each worker gets its own throwaway directory.
const dir = mkdtempSync(join(tmpdir(), 'feynman-test-storage-'))
// Never let a test pick up the real feynman.config.json with the house's device hosts.
process.env.FEYNMAN_CONFIG = join(dir, 'feynman.config.json')
process.env.FEYNMAN_DATA_DIR = join(dir, 'data')

afterAll(() => {
  rmSync(dir, { recursive: true, force: true })
})

import type { BaseAdapter } from './base'
import { KostalAdapter } from './kostal'
import { MyPvAdapter } from './mypv'

export type AdapterFactories = Record<string, () => BaseAdapter<unknown>>

// One line per device type. The key is the block name in feynman.config.json "devices".
export const ADAPTERS: AdapterFactories = {
  kostal: () => new KostalAdapter(),
  mypv: () => new MyPvAdapter(),
}

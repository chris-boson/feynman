import { z } from 'zod'

// Device hosts come from user config and are fetched server-side, so block loopback and the cloud metadata range.
export const isSSRFSafeHost = (host: string): boolean => !/^(127\.|169\.254\.)/.test(host)

export const lanHostSchema = (description: string) =>
  z
    .string()
    .min(1, 'Host is required')
    .refine(isSSRFSafeHost, { message: 'Host must not be a loopback or link-local address' })
    .describe(description)

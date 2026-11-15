import { z } from 'zod'
import type { IntegrationState } from '../../types'

// Values mirror pyporscheconnectapi 0.2.11 const.py (the My Porsche Android app's own client identity).
// Porsche changes these without notice; when login breaks, compare with the library's const.py first.
export const PORSCHE_AUTH_HOST = 'identity.porsche.com'
export const PORSCHE_AUTHORIZE_URL = `https://${PORSCHE_AUTH_HOST}/authorize`
export const PORSCHE_TOKEN_URL = `https://${PORSCHE_AUTH_HOST}/oauth/token`
export const PORSCHE_REDIRECT_URI = 'https://security.porsche.com/auth/en-GB/app/callback'
export const PORSCHE_AUDIENCE = 'https://api.porsche.com'
export const PORSCHE_CLIENT_ID = 'XhygisuebbrqQ80byOuU5VncxLIm8E6H'
export const PORSCHE_X_CLIENT_ID = '41843fb4-691d-4970-85c7-2673e8ecef40'
export const PORSCHE_USER_AGENT = 'de.porsche.one/21.26.46-row+195601 (android)'
export const PORSCHE_API_BASE_URL = 'https://api.ppa.porsche.com/app'

// The token must carry the same scopes the app asks for, including the manage* ones, even though this
// adapter never sends a command: the client is only authorised for the app's exact scope set.
export const PORSCHE_SCOPES = [
  'openid',
  'profile',
  'email',
  'offline_access',
  'mbb',
  'ssodb',
  'badge',
  'vin',
  'dealers',
  'cars',
  'charging',
  'manageCharging',
  'plugAndCharge',
  'climatisation',
  'manageClimatisation',
  'pid:user_profile.porscheid:read',
  'pid:user_profile.name:read',
  'pid:user_profile.vehicles:read',
  'pid:user_profile.dealers:read',
  'pid:user_profile.emails:read',
  'pid:user_profile.phones:read',
  'pid:user_profile.addresses:read',
  'pid:user_profile.birthdate:read',
  'pid:user_profile.locale:read',
  'pid:user_profile.legal:read',
]

// Polling faster than ~30 min reportedly earns HTTP 429 after a few hours (pyporscheconnectapi#46,
// ha-porscheconnect#318); the HA integration's default is 1920 s.
export const PORSCHE_DEFAULT_POLL_INTERVAL_MS = 32 * 60_000
export const PORSCHE_MIN_POLL_INTERVAL_MS = 15 * 60_000

export const porscheConfigSchema = z.object({
  email: z
    .string()
    .email()
    .optional()
    .describe('Porsche ID e-mail. Leave empty to use the PORSCHE_EMAIL environment variable.'),
  password: z
    .string()
    .min(1)
    .optional()
    .describe('Porsche ID password. Leave empty to use the PORSCHE_PASSWORD environment variable.'),
  vin: z.string().length(17).optional().describe('Only needed when the account has more than one vehicle'),
  pollIntervalMs: z
    .number()
    .int()
    .min(PORSCHE_MIN_POLL_INTERVAL_MS)
    .max(24 * 60 * 60_000)
    .default(PORSCHE_DEFAULT_POLL_INTERVAL_MS)
    .optional()
    .describe('Poll interval in milliseconds'),
})

export type PorscheConfig = z.infer<typeof porscheConfigSchema>

export interface PorscheCredentials {
  email: string
  password: string
}

export type PorscheLoginBlockReason =
  | 'captcha_required'
  | 'wrong_credentials'
  | 'account_locked'
  | 'passkey_enrollment'
  | 'login_flow_changed'

export interface PorscheTokenInfo {
  expiresInSeconds: number
  hasRefreshToken: boolean
}

// The API sends loosely typed JSON whose shape differs between model years, so everything is unknown.
export interface PorscheMeasurement {
  key?: unknown
  status?: { isEnabled?: unknown; [key: string]: unknown }
  value?: unknown
}

export interface PorscheVehicleSummary {
  vin?: unknown
  modelName?: unknown
  modelType?: { year?: unknown; engine?: unknown; [key: string]: unknown }
  [key: string]: unknown
}

export interface PorscheOverview extends PorscheVehicleSummary {
  measurements?: PorscheMeasurement[]
  commands?: unknown[]
}

export interface PorscheChargingProfileSummary {
  id: number | string | null
  minSocPercent: number | null
}

export interface PorscheState extends IntegrationState {
  socPercent: number | null
  electricRangeKm: number | null
  // Raw CHARGING_SUMMARY.status, e.g. CHARGING, NOT_PLUGGED, CHARGING_COMPLETED.
  chargingStatus: string | null
  // Derived from chargingStatus; null when the status is one we have not seen documented.
  pluggedIn: boolean | null
  charging: boolean | null
  // CHARGING_RATE.chargingPower is in kW (ha-porscheconnect sensor unit), not W.
  chargingPowerKw: number | null
  // CHARGING_SUMMARY.mode: DIRECT, PROFILE, SINGLE_DEPARTURE, CYCLIC_DEPARTURE.
  chargingMode: string | null
  directChargingActive: boolean | null
  targetSocPercent: number | null
  chargingEndsAt: string | null
  activeChargingProfile: PorscheChargingProfileSummary | null
  climatisationActive: boolean | null
  climatisationTargetC: number | null
  // When the car last reported to Porsche. Stored data from a sleeping car can be hours old while online is true.
  vehicleReportedAt: string | null
  remoteAccessEnabled: boolean | null
  privacyMode: boolean | null
  modelName: string | null
  modelYear: string | null
  // False until the mapping has been compared against the real car.
  fieldMappingVerified: false
  unavailableFields: string[]
}

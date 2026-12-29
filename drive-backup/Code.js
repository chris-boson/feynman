/* Runs in Google Apps Script, see README.md. */

const FOLDER = 'Feynman backup'
const DAY = 86400000
const QUARTER = 15 * 60000
const AWAIR = 'https://developer-apis.awair.is/v1/users/self/devices'
const DRIVE = 'https://www.googleapis.com/drive/v3/files'

// Awair's limits: 7 days a request, 100 requests a day, which the iPhone app shares.
const LONGEST = 7 * DAY
const MOST_REQUESTS = 30
// A monitor may have been unplugged for some weeks. Longer than that, and it probably wasn't there yet.
const MOST_EMPTY_WEEKS = 8
// Values that the monitor uploaded late.
const OVERLAP = 2 * DAY

const AIR_SENSORS = ['co2', 'temp', 'humid', 'voc', 'pm25']
const AIR_COLUMNS =
  'time_utc,score,co2_ppm,temperature_c,humidity_percent,voc_ppb,pm25_ug_m3'
const KINDS = {
  // battery_w is positive while discharging, inverter_w negative while charging from the grid.
  energy: {
    columns:
      'time_utc,solar_w,battery_w,battery_percent,house_from_battery_w,house_from_solar_w,house_from_grid_w,inverter_w,house_w',
    toKey: (value) => {
      if (!Number.isFinite(value) || value < Date.UTC(2000, 0)) return null
      return toTime(value)
    },
    toFile: (key) => `energy-${key.slice(0, 7)}.csv`,
  },
  days: {
    columns:
      'day,solar_wh,house_wh,house_from_solar_wh,house_from_battery_wh,house_from_grid_wh,bought_wh,fed_in_wh,battery_in_wh,battery_out_wh',
    toKey: (value) => (/^\d{4}-\d\d-\d\d$/.test(value) ? value : null),
    toFile: () => 'energy-days.csv',
  },
}

/** Start this once by hand, after AWAIR_TOKEN was added to the script properties. */
function setup() {
  if (!property('AWAIR_TOKEN'))
    throw new Error(
      'Add AWAIR_TOKEN under Project Settings > Script Properties first.'
    )
  if (!property('KEY')) {
    const random = Utilities.getUuid() + Utilities.getUuid()
    setProperty('KEY', random.replace(/-/g, ''))
  }
  const isScheduled = ScriptApp.getProjectTriggers().some(
    (trigger) => trigger.getHandlerFunction() === 'runDaily'
  )
  if (!isScheduled)
    ScriptApp.newTrigger('runDaily').timeBased().everyDays(1).atHour(4).create()
  runDaily()
  console.log(`Done. The key for the iPhone app: ${property('KEY')}`)
}

/** Google sends an email about a scheduled run that throws, so throwing is the alarm. */
function runDaily() {
  withLock(backUpAir)
  const now = Date.now()
  const newestAir = Number(property('NEWEST_AIR'))
  if (newestAir && now - newestAir > 14 * DAY)
    throw new Error('No new air values from Awair for two weeks.')
  const lastEnergy = Number(property('LAST_ENERGY'))
  if (lastEnergy && now - lastEnergy > 30 * DAY)
    throw new Error(
      'No energy values from the iPhone app for 30 days. Open the app at home.'
    )
}

/** Takes energy values from the iPhone app. It only ever adds, and never gives anything back. */
function doPost(event) {
  let answer
  try {
    const { key, kind, rows } = JSON.parse(event.postData.contents)
    if (!property('KEY') || key !== property('KEY'))
      throw new Error('The backup key is wrong.')
    answer = { ok: true, stored: withLock(() => storeEnergy(kind, rows)) }
  } catch (error) {
    answer = { ok: false, error: error.message }
  }
  return ContentService.createTextOutput(JSON.stringify(answer)).setMimeType(
    ContentService.MimeType.JSON
  )
}

function storeEnergy(kind, rows) {
  const format = Object.hasOwn(KINDS, kind) ? KINDS[kind] : null
  if (!format || !Array.isArray(rows))
    throw new Error('The backup script is too old for this app.')
  const width = format.columns.split(',').length
  const isValue = (value) => value === null || Number.isFinite(value)
  const keyed = rows.map((row) => {
    const isRow = Array.isArray(row) && row.length === width
    const key = isRow && format.toKey(row[0])
    if (!key || !row.slice(1).every(isValue))
      throw new Error('The backup got values it does not understand.')
    return [key, ...row.slice(1)]
  })
  store(keyed, format.columns, format.toFile)
  if (kind === 'energy' && rows.length) setProperty('LAST_ENERGY', Date.now())
  return keyed.length
}

function backUpAir() {
  const folder = findFolder()
  const now = Math.floor(Date.now() / QUARTER) * QUARTER
  const saved = JSON.parse(property('AIR_PROGRESS') || 'null')
  // In a new folder, everything has to be loaded again.
  const progress =
    saved && saved.folder === folder
      ? saved
      : { folder, from: now, to: now, emptyWeeks: 0 }
  const isFirst = progress !== saved
  let requests = 0
  let device

  const load = (from, to) => {
    requests += 1
    device = device || findMonitor()
    const rows = airValues(device, from, to)
    store(rows, AIR_COLUMNS, (key) => `air-${key.slice(0, 7)}.csv`)
    const newest = Math.max(0, ...rows.map(([key]) => Date.parse(key)))
    if (newest > Number(property('NEWEST_AIR')))
      setProperty('NEWEST_AIR', newest)
    return rows.length
  }
  // Only after the values are stored, so that a failed stretch is asked for again.
  const save = () => setProperty('AIR_PROGRESS', JSON.stringify(progress))

  try {
    let isCurrent = isFirst
    while (!isCurrent && requests < MOST_REQUESTS) {
      const from = progress.to - OVERLAP
      const to = Math.min(now, from + LONGEST)
      load(from, to)
      progress.to = to
      isCurrent = to === now
      save()
    }
    while (progress.emptyWeeks < MOST_EMPTY_WEEKS && requests < MOST_REQUESTS) {
      const from = progress.from - LONGEST
      const count = load(from, progress.from)
      progress.from = from
      progress.emptyWeeks = count ? 0 : progress.emptyWeeks + 1
      save()
    }
  } catch (error) {
    if (!error.isDailyLimit) throw error
    console.log(
      'Awair allows no more requests today. The rest follows tomorrow.'
    )
  }
}

function findMonitor() {
  const { devices } = askAwair(AWAIR)
  const found =
    devices.find(({ deviceType }) => deviceType === 'awair-element') ||
    devices[0]
  if (!found) throw new Error('There is no Awair in the account of this token.')
  return `${AWAIR}/${found.deviceType}/${found.deviceId}`
}

function airValues(device, from, to) {
  const { data } = askAwair(
    `${device}/air-data/15-min-avg?from=${toTime(from)}&to=${toTime(to)}` +
      '&limit=672&desc=false&fahrenheit=false'
  )
  return data.map(({ timestamp, score, sensors }) => {
    const values = Object.fromEntries(
      sensors.map(({ comp, value }) => [comp, value])
    )
    return [
      toTime(Date.parse(timestamp)),
      score,
      ...AIR_SENSORS.map((sensor) => values[sensor]),
    ]
  })
}

function askAwair(url) {
  const response = UrlFetchApp.fetch(url, {
    headers: { Authorization: `Bearer ${property('AWAIR_TOKEN').trim()}` },
    muteHttpExceptions: true,
  })
  const status = response.getResponseCode()
  if (status === 200) return JSON.parse(response.getContentText())
  if (status === 401 || status === 403)
    throw new Error('Awair did not accept the token in AWAIR_TOKEN.')
  const error = new Error(`Awair answered with error ${status}.`)
  error.isDailyLimit = status === 429
  throw error
}

/** Adds rows to their files. The first value of a row is its key. */
function store(rows, columns, toFile) {
  const byFile = new Map()
  for (const row of rows) {
    const name = toFile(row[0])
    if (!byFile.has(name)) byFile.set(name, [])
    byFile.get(name).push(row)
  }
  if (!byFile.size) return
  const folder = findFolder()
  for (const [name, added] of byFile) {
    const id = findFile(name, folder)
    const before = askDrive(`${DRIVE}/${id}?alt=media`).getContentText()
    const after = merge(name, before, added, columns)
    if (after !== before)
      askDrive(
        `https://www.googleapis.com/upload/drive/v3/files/${id}?uploadType=media`,
        { method: 'patch', contentType: 'text/csv', payload: after }
      )
  }
}

function merge(name, text, added, columns) {
  const [header, ...lines] = text.trim().split(/\r?\n/)
  if (header && header !== columns)
    throw new Error(`${name} in Google Drive was changed by hand.`)
  const rows = new Map(
    lines.map((line) => line.split(',')).map((row) => [row[0], row])
  )
  for (const row of added) {
    const old = rows.get(row[0]) || []
    rows.set(
      row[0],
      row.map((value, index) => value ?? old[index] ?? '')
    )
  }
  const sorted = [...rows.keys()].sort().map((key) => rows.get(key).join(','))
  return [columns, ...sorted].join('\n') + '\n'
}

function findFolder() {
  return findOrCreate('FOLDER', {
    name: FOLDER,
    mimeType: 'application/vnd.google-apps.folder',
  })
}

function findFile(name, folder) {
  return findOrCreate(`FILE_${name}`, {
    name,
    mimeType: 'text/csv',
    parents: [folder],
  })
}

/** By id, so that you can rename and move things, and because a search may miss a new file. */
function findOrCreate(propertyName, metadata) {
  const id = property(propertyName)
  if (id) {
    const response = askDrive(`${DRIVE}/${id}?fields=id,trashed`, {}, [404])
    if (
      response.getResponseCode() === 200 &&
      !JSON.parse(response.getContentText()).trashed
    )
      return id
  }
  const response = askDrive(DRIVE, {
    method: 'post',
    contentType: 'application/json',
    payload: JSON.stringify(metadata),
  })
  const created = JSON.parse(response.getContentText()).id
  setProperty(propertyName, created)
  return created
}

function askDrive(url, options = {}, expected = []) {
  const response = UrlFetchApp.fetch(url, {
    ...options,
    headers: { Authorization: `Bearer ${ScriptApp.getOAuthToken()}` },
    muteHttpExceptions: true,
  })
  const status = response.getResponseCode()
  if (status !== 200 && !expected.includes(status))
    throw new Error(`Google Drive answered with error ${status}.`)
  return response
}

function withLock(work) {
  const lock = LockService.getScriptLock()
  lock.waitLock(60000)
  try {
    return work()
  } finally {
    lock.releaseLock()
  }
}

function toTime(milliseconds) {
  return new Date(milliseconds).toISOString().slice(0, 19) + 'Z'
}

function property(name) {
  return PropertiesService.getScriptProperties().getProperty(name)
}

function setProperty(name, value) {
  PropertiesService.getScriptProperties().setProperty(name, String(value))
}

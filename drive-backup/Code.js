/* Runs in Google Apps Script, see README.md. */

const FOLDER = 'Feynman backup'
const DAY = 86400000
const QUARTER = 15 * 60000
const AWAIR = 'https://developer-apis.awair.is/v1/users/self/devices'
const DRIVE = 'https://www.googleapis.com/drive/v3/files'

// Awair's limits: 7 days a request, 100 requests a day for each monitor, which the iPhone app shares.
const LONGEST = 7 * DAY
const MOST_REQUESTS = 30
// Google stops a run after 6 minutes.
const LONGEST_RUN = 4 * 60000
// A monitor may have been unplugged for some weeks. Longer than that, and it probably wasn't there yet.
const MOST_EMPTY_WEEKS = 8
// Values that the monitor uploaded late.
const OVERLAP = 2 * DAY

const AIR_SENSORS = ['co2', 'temp', 'humid', 'voc', 'pm25']
const AIR_COLUMNS =
  'time_utc,score,co2_ppm,temperature_c,humidity_percent,voc_ppb,pm25_ug_m3'
const timeKey = (value) =>
  Number.isFinite(value) && value >= Date.UTC(2000, 0) ? toTime(value) : null

const KINDS = {
  // battery_w is positive while discharging, inverter_w negative while charging from the grid.
  energy: {
    columns:
      'time_utc,solar_w,battery_w,battery_percent,house_from_battery_w,house_from_solar_w,house_from_grid_w,inverter_w,house_w',
    toKey: timeKey,
    toFile: (key) => `energy-${key.slice(0, 7)}.csv`,
  },
  days: {
    columns:
      'day,solar_wh,house_wh,house_from_solar_wh,house_from_battery_wh,house_from_grid_wh,bought_wh,fed_in_wh,battery_in_wh,battery_out_wh',
    toKey: (value) => (/^\d{4}-\d\d-\d\d$/.test(value) ? value : null),
    toFile: () => 'energy-days.csv',
  },
  // The heating rod's energy in a quarter of an hour, and the water's mean temperature.
  rod: {
    columns: 'time_utc,rod_wh,water_c',
    toKey: timeKey,
    toFile: (key) => `rod-${key.slice(0, 7)}.csv`,
  },
  // Hours and starts are running totals.
  boiler: {
    columns: 'time_utc,burner_hours,burner_starts,boiler_c',
    toKey: timeKey,
    toFile: (key) => `boiler-${key.slice(0, 4)}.csv`,
  },
  // The blinds' weather station, by the quarter of an hour.
  weather: {
    columns: 'time_utc,wind_m_s,light_klx,temperature_c,rain',
    toKey: timeKey,
    toFile: (key) => `weather-${key.slice(0, 7)}.csv`,
  },
  // The router's counters, which start from zero when it restarts. Names come last, because they may be quoted.
  usage: {
    columns: 'time_utc,device,bytes,names',
    keyWidth: 2,
    toKey: timeKey,
    toFile: (key) => `data-use-${key.slice(0, 7)}.csv`,
    toValues: ([device, bytes, names]) =>
      /^(total|[0-9a-f]{8})$/.test(device) &&
      Number.isFinite(bytes) &&
      bytes >= 0 &&
      typeof names === 'string'
        ? [device, bytes, toText(names)]
        : null,
  },
}

const OIL_FILE = 'oil.csv'
const OIL_COLUMNS = 'id,day,type,litres,note'
// The oil meter's value, litres delivered, and litres in the tank.
const OIL_TYPES = ['reading', 'delivery', 'level']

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
  ignoreDailyLimit(backUpAir)
  const now = Date.now()
  const lastEnergy = Number(property('LAST_ENERGY'))
  if (lastEnergy && now - lastEnergy > 30 * DAY)
    throw new Error(
      'No energy values from the iPhone app for 30 days. Open the app at home.'
    )
}

/** Takes values from the iPhone app, and never gives anything back. */
function doPost(event) {
  let answer
  try {
    const request = JSON.parse(event.postData.contents)
    const { key, kind, rows } = request
    if (!property('KEY') || key !== property('KEY'))
      throw new Error('The backup key is wrong.')
    const stored = kind === 'oil' ? storeOil(request) : storeRows(kind, rows)
    answer = { ok: true, stored }
  } catch (error) {
    answer = { ok: false, error: error.message }
  }
  return ContentService.createTextOutput(JSON.stringify(answer)).setMimeType(
    ContentService.MimeType.JSON
  )
}

function storeRows(kind, rows) {
  const format = Object.hasOwn(KINDS, kind) ? KINDS[kind] : null
  if (!format || !Array.isArray(rows))
    throw new Error('The backup script is too old for this app.')
  const width = format.columns.split(',').length
  const isValue = (value) => value === null || Number.isFinite(value)
  const toValues =
    format.toValues || ((values) => (values.every(isValue) ? values : null))
  const keyed = rows.map((row) => {
    const isRow = Array.isArray(row) && row.length === width
    const key = isRow && format.toKey(row[0])
    const values = key && toValues(row.slice(1))
    if (!values)
      throw new Error('The backup got values it does not understand.')
    return [key, ...values]
  })
  store(keyed, format.columns, format.toFile, format.keyWidth)
  if (kind === 'energy' && rows.length) setProperty('LAST_ENERGY', Date.now())
  return keyed.length
}

/** Entries can be changed and deleted in the app, so its list replaces the stored one. */
function storeOil({ install, revision, rows }) {
  const isOil = (row) => {
    if (!Array.isArray(row) || row.length !== 5) return false
    const [id, day, type, litres, note] = row
    return (
      typeof id === 'string' &&
      /^[A-Za-z0-9][\w-]{0,63}$/.test(id) &&
      KINDS.days.toKey(day) &&
      OIL_TYPES.includes(type) &&
      Number.isFinite(litres) &&
      litres >= 0 &&
      typeof note === 'string'
    )
  }
  if (
    typeof install !== 'string' ||
    !install ||
    !Number.isInteger(revision) ||
    !Array.isArray(rows) ||
    !rows.every(isOil)
  )
    throw new Error('The backup got oil readings it does not understand.')
  const ids = new Set(rows.map(([id]) => id))
  if (ids.size !== rows.length)
    throw new Error('The backup got the same oil reading twice.')
  if (!rows.length) throw new Error('The backup got no oil readings.')

  return withLock(() => {
    const folder = findFolder()
    const id = findFile(OIL_FILE, folder)
    const before = askDrive(`${DRIVE}/${id}?alt=media`).getContentText()
    checkOil(before, ids, { install, revision })
    const after = toOilFile(rows)
    const month = `oil-${toTime(Date.now()).slice(0, 7)}.csv`
    upload(findFile(month, folder), after)
    upload(id, after)
    setProperty('OIL', JSON.stringify({ install, revision }))
    return rows.length
  })
}

/** Without a stored list there is nothing to lose, so deleting the file is the way out of a refusal. */
function checkOil(text, ids, { install, revision }) {
  const stored = readRows(OIL_FILE, text, OIL_COLUMNS).map(([id]) => id)
  if (!stored.length) return
  if (ids.size * 2 < stored.length)
    throw new Error(
      'More than half of the oil readings in Drive would be lost.'
    )
  const last = JSON.parse(property('OIL') || 'null')
  if (last && last.install === install) {
    if (revision < last.revision)
      throw new Error('Google Drive has newer oil readings than this app.')
    // A reinstalled app may start from an old list, whatever its revision is.
  } else if (stored.some((id) => !ids.has(id)))
    throw new Error(
      'Google Drive has oil readings that are missing in this app.'
    )
}

function toOilFile(rows) {
  const lines = [...rows]
    .sort((a, b) => (a[1] + a[0] < b[1] + b[0] ? -1 : 1))
    .map(([id, day, type, litres, note]) =>
      [id, day, type, litres, toText(note)].join(',')
    )
  return [OIL_COLUMNS, ...lines].join('\n') + '\n'
}

/** A note on one line, which a spreadsheet doesn't take for a formula. */
function toText(note) {
  const line = note.replace(/\s+/g, ' ').trim()
  const safe = /^[=+\-@]/.test(line) ? `'${line}` : line
  return /[",]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe
}

/** One monitor's trouble doesn't keep the others from being saved. */
function backUpAir() {
  const folder = withLock(findFolder)
  const { devices } = askAwair(AWAIR)
  if (!devices.length)
    throw new Error('There is no Awair in the account of this token.')
  const deadline = Date.now() + LONGEST_RUN
  const problems = []
  for (const device of devices) {
    try {
      ignoreDailyLimit(() => backUpMonitor(device, folder, deadline))
    } catch (error) {
      problems.push(`${device.name || device.deviceType}: ${error.message}`)
    }
  }
  if (problems.length) throw new Error(problems.join(' '))
}

function backUpMonitor({ deviceType, deviceId, name }, folder, deadline) {
  const now = Math.floor(Date.now() / QUARTER) * QUARTER
  const propertyName = `AIR_${deviceType}_${deviceId}`
  const saved = JSON.parse(property(propertyName) || 'null')
  // In a new folder, everything has to be loaded again.
  const isFirst = !saved || saved.folder !== folder
  // The label stays when the monitor is renamed, so that its files stay together.
  const progress = isFirst
    ? {
        folder,
        label: `${toLabel(name || deviceType)}-${deviceId}`,
        from: now,
        to: now,
        emptyWeeks: 0,
        newest: 0,
      }
    : saved
  let requests = 0

  const load = (from, to) => {
    requests += 1
    const rows = airValues(`${AWAIR}/${deviceType}/${deviceId}`, from, to)
    store(
      rows,
      AIR_COLUMNS,
      (key) => `air-${progress.label}-${key.slice(0, 7)}.csv`
    )
    progress.newest = Math.max(
      progress.newest,
      ...rows.map(([key]) => Date.parse(key))
    )
    return rows.length
  }
  // Only after the values are stored, so that a failed stretch is asked for again.
  const save = () => setProperty(propertyName, JSON.stringify(progress))
  const mayAsk = () => requests < MOST_REQUESTS && Date.now() < deadline

  let isCurrent = isFirst
  while (!isCurrent && mayAsk()) {
    const from = progress.to - OVERLAP
    const to = Math.min(now, from + LONGEST)
    load(from, to)
    progress.to = to
    isCurrent = to === now
    save()
  }
  while (progress.emptyWeeks < MOST_EMPTY_WEEKS && mayAsk()) {
    const from = progress.from - LONGEST
    let count = 0
    try {
      count = load(from, progress.from)
    } catch (error) {
      // Awair may refuse to answer for times that it no longer has.
      if (!error.isRefused) throw error
    }
    progress.from = from
    progress.emptyWeeks = count ? 0 : progress.emptyWeeks + 1
    save()
  }
  console.log(`${progress.label}: loaded back to ${toTime(progress.from)}`)

  const silence = now - progress.newest
  // Only for a week, because a monitor may have been put away for good.
  if (progress.newest && silence > 14 * DAY && silence < 21 * DAY)
    throw new Error('No new air values for two weeks.')
}

function ignoreDailyLimit(work) {
  try {
    work()
  } catch (error) {
    if (!error.isDailyLimit) throw error
    console.log(
      'Awair allows no more requests today. The rest follows tomorrow.'
    )
  }
}

function toLabel(name) {
  const plain = name.normalize('NFKD').toLowerCase()
  return plain
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-|-$/g, '')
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
  error.isRefused = status >= 400 && status < 500 && status !== 429
  throw error
}

/** Adds rows to their files. The first values of a row are its key. */
function store(rows, columns, toFile, keyWidth = 1) {
  if (rows.length) withLock(() => storeInFiles(rows, columns, toFile, keyWidth))
}

function storeInFiles(rows, columns, toFile, keyWidth) {
  const byFile = new Map()
  for (const row of rows) {
    const name = toFile(row[0])
    if (!byFile.has(name)) byFile.set(name, [])
    byFile.get(name).push(row)
  }
  const folder = findFolder()
  for (const [name, added] of byFile) {
    const id = findFile(name, folder)
    const before = askDrive(`${DRIVE}/${id}?alt=media`).getContentText()
    const after = merge(name, before, added, columns, keyWidth)
    if (after !== before) upload(id, after)
  }
}

function upload(id, text) {
  askDrive(
    `https://www.googleapis.com/upload/drive/v3/files/${id}?uploadType=media`,
    { method: 'patch', contentType: 'text/csv', payload: text }
  )
}

/** The columns are only split at commas, so quoted text has to come last. */
function readRows(name, text, columns) {
  const [header, ...lines] = text.trim().split(/\r?\n/)
  if (header && header !== columns)
    throw new Error(`${name} in Google Drive was changed by hand.`)
  return lines.map((line) => line.split(','))
}

function merge(name, text, added, columns, keyWidth) {
  const keyOf = (row) => row.slice(0, keyWidth).join()
  const rows = new Map(
    readRows(name, text, columns).map((row) => [keyOf(row), row])
  )
  for (const row of added) {
    const old = rows.get(keyOf(row)) || []
    rows.set(
      keyOf(row),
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

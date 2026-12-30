/* Runs in Google Apps Script, see README.md. */

const FOLDER = 'Feynman backup'
const DAY = 86400000
const QUARTER = 15 * 60000
const AWAIR = 'https://developer-apis.awair.is/v1/users/self/devices'
const DRIVE = 'https://www.googleapis.com/drive/v3/files'

const MY_PV = 'https://api.my-pv.com/api/v1/device'
// Google stops a run after 6 minutes.
const LONGEST_RUN = 4 * 60000

// Awair's limits: 7 days a request, 100 requests a day for each monitor, which the iPhone app shares.
const AIR_LIMITS = {
  longest: 7 * DAY,
  mostRequests: 30,
  // A monitor may have been unplugged for some weeks. Longer than that, and it probably wasn't there yet.
  mostEmpty: 8,
  // Values that the monitor uploaded late.
  overlap: 2 * DAY,
}
// my-PV's limits: 3000 values a request, 50 requests a day, which the iPhone app shares.
const ROD_LIMITS = {
  longest: 30 * DAY,
  mostRequests: 20,
  // The rod's history has a gap of seven months.
  mostEmpty: 9,
  overlap: 2 * DAY,
}

const AIR_SENSORS = ['co2', 'temp', 'humid', 'voc', 'pm25']
const AIR_COLUMNS =
  'time_utc,score,co2_ppm,temperature_c,humidity_percent,voc_ppb,pm25_ug_m3'
const ROD_COLUMNS = 'time_utc,rod_wh,water_c'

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
  // Hours and starts are running totals.
  boiler: {
    columns: 'time_utc,burner_hours,burner_starts,boiler_c',
    toKey: timeKey,
    toFile: (key) => `boiler-${key.slice(0, 4)}.csv`,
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
  const deadline = Date.now() + LONGEST_RUN
  // The rod first, because it needs fewer requests.
  const problems = [
    ...problemsOf('Heating rod', () => backUpRod(deadline)),
    ...problemsOf('Awair', () => backUpAir(deadline)),
    ...problemsOf('Energy', checkEnergy),
  ]
  if (problems.length) throw new Error(problems.join(' '))
}

/** One source's trouble doesn't keep the others from being saved. */
function problemsOf(name, work) {
  try {
    work()
  } catch (error) {
    if (!error.isDailyLimit) return [`${name}: ${error.message}`]
    console.log(
      `${name}: no more requests are allowed today. The rest follows tomorrow.`
    )
  }
  return []
}

function checkEnergy() {
  const last = Number(property('LAST_ENERGY'))
  if (last && Date.now() - last > 30 * DAY)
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
    const stored = kind === 'oil' ? storeOil(request) : storeEnergy(kind, rows)
    answer = { ok: true, stored }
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

function backUpAir(deadline) {
  const folder = withLock(findFolder)
  const { devices } = askAwair(AWAIR)
  if (!devices.length)
    throw new Error('There is no Awair in the account of this token.')
  const problems = devices.flatMap((device) =>
    problemsOf(device.name || device.deviceType, () =>
      backUpMonitor(device, folder, deadline)
    )
  )
  if (problems.length) throw new Error(problems.join(' '))
}

function backUpMonitor({ deviceType, deviceId, name }, folder, deadline) {
  const now = Math.floor(Date.now() / QUARTER) * QUARTER
  const propertyName = `AIR_${deviceType}_${deviceId}`
  // The label stays when the monitor is renamed, so that its files stay together.
  const label = `${toLabel(name || deviceType)}-${deviceId}`
  const progress = startOrGoOn(propertyName, { folder, label }, now)
  catchUp(propertyName, progress, now, AIR_LIMITS, deadline, (from, to) => {
    const rows = airValues(`${AWAIR}/${deviceType}/${deviceId}`, from, to)
    store(
      rows,
      AIR_COLUMNS,
      (key) => `air-${progress.label}-${key.slice(0, 7)}.csv`
    )
    return rows
  })
}

/** The heating rod is optional: it needs MYPV_TOKEN and MYPV_SERIAL in the script properties. */
function backUpRod(deadline) {
  const token = (property('MYPV_TOKEN') || '').trim()
  const serial = (property('MYPV_SERIAL') || '').trim()
  if (!token && !serial) return
  if (!token || !/^\d{16}$/.test(serial))
    throw new Error(
      'Add both MYPV_TOKEN and MYPV_SERIAL, the 16 digits of the serial number.'
    )
  const today = Utilities.formatDate(new Date(), 'Europe/Berlin', 'yyyy-MM-dd')
  // my-PV is asked for whole days, including today.
  const end = Date.parse(today) + DAY
  const folder = withLock(findFolder)
  const progress = startOrGoOn('ROD', { folder, label: 'rod' }, end)
  catchUp('ROD', progress, end, ROD_LIMITS, deadline, (from, to) => {
    const rows = rodValues(serial, token, from, to)
    store(rows, ROD_COLUMNS, (key) => `rod-${key.slice(0, 7)}.csv`)
    return rows
  })
}

/** The token could also control the rod, so this only ever reads. */
function rodValues(serial, token, from, to) {
  const values = askCloud(
    `${MY_PV}/${serial}/logdata?beginDate=${toDay(from)}&endDate=${toDay(to - DAY)}` +
      '&timezone=Europe%2FBerlin&interval=15m',
    token,
    'my-PV',
    'MYPV_TOKEN'
  )
  // An empty stretch may come as an empty list.
  return Object.entries(values).flatMap(([time, fields]) => {
    const key = timeKey(Date.parse(time))
    if (!key) throw new Error('my-PV gave an unexpected answer.')
    const energy = fields.i_power?.sum
    const water = fields.i_temp1?.mean
    const isKnown = Number.isFinite(energy) || Number.isFinite(water)
    // my-PV gives the temperature in tenths of a degree.
    return isKnown
      ? [[key, energy, Number.isFinite(water) ? water / 10 : null]]
      : []
  })
}

/** In a new folder, everything has to be loaded again. */
function startOrGoOn(propertyName, { folder, label }, now) {
  const saved = JSON.parse(property(propertyName) || 'null')
  if (saved && saved.folder === folder) return saved
  return { folder, label, from: now, to: null, emptyWeeks: 0, newest: 0 }
}

/** Loads what is new, then older values until there are none. */
function catchUp(propertyName, progress, now, limits, deadline, loadAndStore) {
  let requests = 0
  const load = (from, to) => {
    requests += 1
    const rows = loadAndStore(from, to)
    progress.newest = Math.max(
      progress.newest,
      ...rows.map(([key]) => Date.parse(key))
    )
    return rows.length
  }
  // Only after the values are stored, so that a failed stretch is asked for again.
  const save = () => setProperty(propertyName, JSON.stringify(progress))
  const mayAsk = () => requests < limits.mostRequests && Date.now() < deadline

  let isCurrent = progress.to === null
  progress.to = progress.to ?? now
  while (!isCurrent && mayAsk()) {
    const from = progress.to - limits.overlap
    const to = Math.min(now, from + limits.longest)
    load(from, to)
    progress.to = to
    isCurrent = to === now
    save()
  }
  while (progress.emptyWeeks < limits.mostEmpty && mayAsk()) {
    const from = progress.from - limits.longest
    let count = 0
    try {
      count = load(from, progress.from)
    } catch (error) {
      // Older times may be refused instead of answered with nothing.
      if (!error.isRefused || !progress.newest) throw error
    }
    progress.from = from
    progress.emptyWeeks = count ? 0 : progress.emptyWeeks + 1
    save()
  }
  console.log(`${progress.label}: loaded back to ${toTime(progress.from)}`)

  const silence = now - progress.newest
  // Only for a week, because a device may have been put away for good.
  if (progress.newest && silence > 14 * DAY && silence < 21 * DAY)
    throw new Error('No new values for two weeks.')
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
  return askCloud(url, property('AWAIR_TOKEN').trim(), 'Awair', 'AWAIR_TOKEN')
}

function askCloud(url, token, name, tokenProperty) {
  const response = UrlFetchApp.fetch(url, {
    headers: { Authorization: `Bearer ${token}` },
    muteHttpExceptions: true,
  })
  const status = response.getResponseCode()
  if (status === 200) return JSON.parse(response.getContentText())
  if (status === 401 || status === 403)
    throw new Error(`${name} did not accept the token in ${tokenProperty}.`)
  const error = new Error(`${name} answered with error ${status}.`)
  error.isDailyLimit = status === 429
  error.isRefused = status >= 400 && status < 500 && status !== 429
  throw error
}

/** Adds rows to their files. The first value of a row is its key. */
function store(rows, columns, toFile) {
  if (rows.length) withLock(() => storeInFiles(rows, columns, toFile))
}

function storeInFiles(rows, columns, toFile) {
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
    const after = merge(name, before, added, columns)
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

function merge(name, text, added, columns) {
  const rows = new Map(
    readRows(name, text, columns).map((row) => [row[0], row])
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

function toDay(milliseconds) {
  return toTime(milliseconds).slice(0, 10)
}

function property(name) {
  return PropertiesService.getScriptProperties().getProperty(name)
}

function setProperty(name, value) {
  PropertiesService.getScriptProperties().setProperty(name, String(value))
}

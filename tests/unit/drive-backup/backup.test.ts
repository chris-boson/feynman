import { readFileSync } from 'fs'
import { resolve } from 'path'
import { runInNewContext } from 'vm'
import { beforeEach, describe, expect, it } from 'vitest'

const source = readFileSync(
  resolve(__dirname, '../../../drive-backup/Code.js'),
  'utf8'
)
const QUARTER = 900_000
const DAY = 86_400_000
const start = Date.UTC(2026, 11, 29, 20)

type Request = { method?: string; payload?: string; url: string }
type Script = {
  setup(): void
  runDaily(): void
  doPost(event: unknown): string
}
type DriveFile = {
  id: string
  name: string
  parent?: string
  text: string
  trashed: boolean
}

/** A Google account with a Drive, and an Awair cloud with some past values. */
function world() {
  const files: DriveFile[] = []
  const properties = new Map<string, string>()
  const triggers: string[] = []
  const awairRequests: { from: number; to: number }[] = []
  const state = {
    now: start,
    awairSince: start - 40 * DAY,
    awairUntil: Infinity,
    awairStatus: 200,
    brokenMonitor: 0,
    refusesBefore: 0,
    monitors: [
      { deviceType: 'awair-element', deviceId: 7, name: 'Büro (oben)' },
    ],
    uploadStatus: 200,
  }

  const answer = (status: number, body: unknown) => ({
    getResponseCode: () => status,
    getContentText: () =>
      typeof body === 'string' ? body : JSON.stringify(body),
  })

  function awair(url: URL) {
    if (state.awairStatus !== 200) return answer(state.awairStatus, {})
    if (url.pathname.endsWith('/devices'))
      return answer(200, {
        devices: state.monitors,
      })
    const from = Date.parse(url.searchParams.get('from')!)
    const to = Date.parse(url.searchParams.get('to')!)
    const id = Number(url.pathname.split('/')[6])
    if (id === state.brokenMonitor) return answer(500, {})
    awairRequests.push({ from, to })
    if (from < state.refusesBefore) return answer(400, {})
    if (to - from > 7 * DAY) return answer(400, {})
    const data = []
    for (
      let t = Math.ceil(from / QUARTER) * QUARTER;
      t < Math.min(to, state.now);
      t += QUARTER
    )
      if (t >= state.awairSince && t < state.awairUntil)
        data.push({
          timestamp: new Date(t).toISOString(),
          score: 90 + id,
          sensors: [
            { comp: 'co2', value: 612.5 },
            { comp: 'temp', value: 21.3 },
          ],
        })
    return answer(200, { data })
  }

  function drive(url: URL, { method = 'get', payload = '' }: Request) {
    const id = url.pathname.split('/files/')[1]
    const file = files.find((f) => f.id === id)
    if (method === 'post') {
      const { name, parents } = JSON.parse(payload)
      const created = {
        id: `f${files.length}`,
        name,
        parent: parents?.[0],
        text: '',
        trashed: false,
      }
      files.push(created)
      return answer(200, { id: created.id })
    }
    if (method === 'patch') {
      if (state.uploadStatus !== 200) return answer(state.uploadStatus, {})
      file!.text = payload
      return answer(200, { id })
    }
    if (!file) return answer(404, {})
    return url.searchParams.get('alt') === 'media'
      ? answer(200, file.text)
      : answer(200, { id, trashed: file.trashed })
  }

  class FakeDate extends Date {
    constructor(value?: number | string) {
      super(value ?? state.now)
    }
    static now() {
      return state.now
    }
  }

  const context = {
    Date: FakeDate,
    console: { log() {} },
    PropertiesService: {
      getScriptProperties: () => ({
        getProperty: (name: string) => properties.get(name) ?? null,
        setProperty: (name: string, value: string) =>
          properties.set(name, value),
      }),
    },
    LockService: {
      getScriptLock: () => ({ waitLock() {}, releaseLock() {} }),
    },
    Utilities: { getUuid: () => 'a1b2-c3d4' },
    ScriptApp: {
      getOAuthToken: () => 'token',
      getProjectTriggers: () =>
        triggers.map((name) => ({ getHandlerFunction: () => name })),
      newTrigger: (name: string) => {
        const builder = {
          timeBased: () => builder,
          everyDays: () => builder,
          atHour: () => builder,
          create: () => triggers.push(name),
        }
        return builder
      },
    },
    ContentService: {
      MimeType: { JSON: 'json' },
      createTextOutput: (text: string) => ({ text, setMimeType: () => text }),
    },
    UrlFetchApp: {
      fetch: (text: string, options: Omit<Request, 'url'> = {}) => {
        const url = new URL(text)
        return url.hostname === 'developer-apis.awair.is'
          ? awair(url)
          : drive(url, { ...options, url: text })
      },
    },
  }
  runInNewContext(source, context)
  const script = context as unknown as Script

  return {
    state,
    files,
    properties,
    triggers,
    awairRequests,
    setup: () => script.setup(),
    daily: () => script.runDaily(),
    post: (body: unknown) =>
      JSON.parse(
        script.doPost({ postData: { contents: JSON.stringify(body) } })
      ),
    lines: (name: string) =>
      files
        .find((f) => f.name === name && !f.trashed)!
        .text.trim()
        .split('\n'),
  }
}

let w: ReturnType<typeof world>
beforeEach(() => {
  w = world()
  w.properties.set('AWAIR_TOKEN', 'secret')
})

const airFiles = () =>
  w.files.filter((f) => f.name.startsWith('air-') && !f.trashed)
const airRows = () =>
  airFiles().reduce((sum, f) => sum + f.text.trim().split('\n').length - 1, 0)

describe('setup', () => {
  it('creates a key and one daily run, also when it is started twice', () => {
    w.setup()
    const key = w.properties.get('KEY')
    w.setup()
    expect(key).toHaveLength(16)
    expect(w.properties.get('KEY')).toBe(key)
    expect(w.triggers).toEqual(['runDaily'])
  })

  it('says what is missing without a token', () => {
    w.properties.delete('AWAIR_TOKEN')
    expect(() => w.setup()).toThrow(/AWAIR_TOKEN/)
  })
})

describe('air values', () => {
  it('saves everything the cloud still has, one file a month', () => {
    w.setup()
    expect(
      airFiles()
        .map((f) => f.name)
        .sort()
    ).toEqual(['air-buro-oben-7-2026-11.csv', 'air-buro-oben-7-2026-12.csv'])
    expect(airRows()).toBe(40 * 96)
    const lines = w.lines('air-buro-oben-7-2026-12.csv')
    expect(lines[0]).toBe(
      'time_utc,score,co2_ppm,temperature_c,humidity_percent,voc_ppb,pm25_ug_m3'
    )
    expect(lines[1]).toBe('2026-12-01T00:00:00Z,97,612.5,21.3,,,')
  })

  it('stops looking after eight empty weeks and stays far below the daily limit', () => {
    w.setup()
    expect(w.awairRequests.length).toBeLessThanOrEqual(30)
    w.awairRequests.length = 0
    w.daily()
    expect(w.awairRequests).toHaveLength(1)
  })

  it('catches up after missed runs without repeating rows', () => {
    w.setup()
    w.state.now += 20 * DAY
    w.daily()
    expect(airRows()).toBe(60 * 96)
    const times = airFiles().flatMap((f) =>
      f.text
        .trim()
        .split('\n')
        .slice(1)
        .map((l) => l.split(',')[0])
    )
    expect(new Set(times).size).toBe(times.length)
  })

  it('keeps values that Awair no longer has', () => {
    w.setup()
    w.state.awairSince = w.state.now
    w.state.now += DAY
    w.daily()
    expect(airRows()).toBe(41 * 96)
  })

  it('asks again for a stretch that could not be saved', () => {
    w.setup()
    const before = airRows()
    w.state.now += DAY
    w.state.uploadStatus = 500
    expect(() => w.daily()).toThrow(/500/)
    w.state.uploadStatus = 200
    w.daily()
    expect(airRows()).toBe(before + 96)
  })

  it('waits for tomorrow when the daily limit is used up', () => {
    w.setup()
    w.state.now += DAY
    w.state.awairStatus = 429
    expect(() => w.daily()).not.toThrow()
  })

  it('fails, so that Google sends an email, when the token stops working', () => {
    w.setup()
    w.state.awairStatus = 401
    expect(() => w.daily()).toThrow(/token/)
  })

  it('fails when there were no new values for two weeks', () => {
    w.setup()
    w.state.awairUntil = w.state.now
    w.state.now += 15 * DAY
    expect(() => w.daily()).toThrow(/No new air values/)
  })

  it('takes a refusal of older values as their end', () => {
    w.state.refusesBefore = start - 21 * DAY
    expect(() => w.setup()).not.toThrow()
    expect(airRows()).toBe(21 * 96)
    w.awairRequests.length = 0
    w.daily()
    expect(w.awairRequests).toHaveLength(1)
  })

  it('stops the alarm after a week, because the monitor may be put away', () => {
    w.setup()
    w.state.awairUntil = w.state.now
    w.state.now += 22 * DAY
    expect(() => w.daily()).not.toThrow()
  })

  it('keeps every monitor in its own files', () => {
    w.state.monitors.push({
      deviceType: 'awair-element',
      deviceId: 8,
      name: '',
    })
    w.setup()
    expect(airRows()).toBe(2 * 40 * 96)
    expect(w.lines('air-awair-element-8-2026-12.csv')[1]).toContain('Z,98,')
    expect(w.lines('air-buro-oben-7-2026-12.csv')[1]).toContain('Z,97,')
  })

  it('goes on in the same files when a monitor is renamed', () => {
    w.setup()
    const count = airFiles().length
    w.state.monitors[0].name = 'Bad'
    w.daily()
    expect(airFiles()).toHaveLength(count)
  })

  it('saves the other monitors when one fails, and says which', () => {
    w.state.monitors.unshift({
      deviceType: 'awair-element',
      deviceId: 8,
      name: 'Bad',
    })
    w.state.brokenMonitor = 8
    expect(() => w.setup()).toThrow(/Bad: .*500/)
    expect(airRows()).toBe(40 * 96)
  })

  it('starts over in a new folder when the old one was deleted', () => {
    w.setup()
    w.files.forEach((f) => (f.trashed = true))
    w.daily()
    expect(airRows()).toBe(40 * 96)
  })
})

describe('energy from the app', () => {
  const at = Date.UTC(2026, 11, 28, 12)
  const row = (time: number, solar: number | null = 1500) => [
    time,
    solar,
    -200,
    55,
    0,
    400,
    0,
    1300,
    400,
  ]
  const send = (kind: string, rows: unknown[]) =>
    w.post({ key: w.properties.get('KEY'), kind, rows })

  beforeEach(() => w.setup())

  it('rejects a wrong or missing key', () => {
    expect(w.post({ key: 'x', kind: 'energy', rows: [row(at)] }).ok).toBe(false)
    expect(w.post({ kind: 'energy', rows: [row(at)] }).ok).toBe(false)
    expect(w.files.some((f) => f.name.startsWith('energy'))).toBe(false)
  })

  it('stores rows by month, sorted, and sending them again changes nothing', () => {
    const rows = [row(at + 300_000), row(at), row(Date.UTC(2026, 10, 2))]
    expect(send('energy', rows)).toEqual({ ok: true, stored: 3 })
    const before = w.lines('energy-2026-12.csv')
    expect(before[1]).toBe('2026-12-28T12:00:00Z,1500,-200,55,0,400,0,1300,400')
    expect(before).toHaveLength(3)
    expect(w.lines('energy-2026-11.csv')).toHaveLength(2)
    send('energy', rows)
    expect(w.lines('energy-2026-12.csv')).toEqual(before)
  })

  it('never replaces a stored value with an unknown one', () => {
    send('energy', [row(at, 1500)])
    send('energy', [row(at, null)])
    expect(w.lines('energy-2026-12.csv')[1]).toContain('Z,1500,')
  })

  it('stores totals per day, with unknown values left empty', () => {
    const total = [
      '2022-06-01',
      30000,
      9000,
      null,
      null,
      100,
      100,
      20000,
      null,
      null,
    ]
    expect(send('days', [total])).toEqual({ ok: true, stored: 1 })
    expect(w.lines('energy-days.csv')[1]).toBe(
      '2022-06-01,30000,9000,,,100,100,20000,,'
    )
  })

  it('refuses a request with anything it does not understand as a whole', () => {
    expect(send('energy', [row(at), ['=1+1']]).ok).toBe(false)
    expect(send('energy', [row(at), [...row(at).slice(0, 8), 'x']]).ok).toBe(
      false
    )
    expect(send('days', [['1.6.2022', 1, 1, 1, 1, 1, 1, 1, 1, 1]]).ok).toBe(
      false
    )
    expect(send('other', []).ok).toBe(false)
    expect(w.files.some((f) => f.name.startsWith('energy'))).toBe(false)
  })

  it('leaves a file alone that someone changed beyond recognition', () => {
    send('energy', [row(at)])
    const file = w.files.find((f) => f.name === 'energy-2026-12.csv')!
    file.text = 'my notes'
    expect(send('energy', [row(at)]).ok).toBe(false)
    expect(file.text).toBe('my notes')
  })

  it('fails when the app sent nothing for 30 days, but only once it has started', () => {
    w.state.now += 31 * DAY
    expect(() => w.daily()).not.toThrow()
    send('energy', [row(at)])
    w.state.now += 31 * DAY
    expect(() => w.daily()).toThrow(/No energy values/)
  })
})

describe('oil readings from the app', () => {
  type Row = [string, string, string, number, string]
  const rows: Row[] = [
    ['b', '2026-12-29', 'reading', 41204, ''],
    ['a', '2026-10-01', 'delivery', 2000, 'Firma "Öl, Müller"'],
    ['c', '2026-01-28', 'level', 4850, ''],
    ['d', '2026-01-27', 'reading', 40000, ''],
  ]
  const send = (list: unknown[], revision = 1, install = 'phone') =>
    w.post({
      key: w.properties.get('KEY'),
      kind: 'oil',
      install,
      revision,
      rows: list,
    })

  beforeEach(() => w.setup())

  it('stores the list by date, and a copy for the month', () => {
    expect(send(rows)).toEqual({ ok: true, stored: 4 })
    expect(w.lines('oil.csv')).toEqual([
      'id,day,type,litres,note',
      'd,2026-01-27,reading,40000,',
      'c,2026-01-28,level,4850,',
      'a,2026-10-01,delivery,2000,"Firma ""Öl, Müller"""',
      'b,2026-12-29,reading,41204,',
    ])
    expect(w.lines('oil-2026-12.csv')).toEqual(w.lines('oil.csv'))
  })

  it('takes over changed and deleted entries, and keeps last month', () => {
    send(rows)
    w.state.now += 10 * DAY
    const changed: Row[] = [['b', '2026-12-29', 'reading', 41240, ''], rows[1]]
    expect(send(changed, 2)).toEqual({ ok: true, stored: 2 })
    expect(w.lines('oil.csv')).toHaveLength(3)
    expect(w.lines('oil.csv')[2]).toContain('41240')
    expect(w.lines('oil-2027-01.csv')).toHaveLength(3)
    expect(w.lines('oil-2026-12.csv')).toHaveLength(5)
  })

  it('takes the same revision again, but not an older one', () => {
    send(rows, 5)
    expect(send(rows, 5).ok).toBe(true)
    expect(send(rows, 4).error).toMatch(/newer/)
  })

  it('takes a list from another install only if nothing would be lost', () => {
    send(rows, 5)
    expect(send(rows.slice(1), 99, 'new').error).toMatch(/missing/)
    expect(w.lines('oil.csv')).toHaveLength(5)
    expect(send(rows, 1, 'new').ok).toBe(true)
    expect(send(rows, 2, 'new').ok).toBe(true)
  })

  it('refuses an empty list and one that lost more than half', () => {
    expect(send([]).ok).toBe(false)
    send(rows)
    expect(send(rows.slice(0, 1), 2).error).toMatch(/half/)
    expect(w.lines('oil.csv')).toHaveLength(5)
  })

  it('starts over when oil.csv was deleted', () => {
    send(rows, 5)
    w.files.find((f) => f.name === 'oil.csv')!.trashed = true
    expect(send(rows.slice(0, 1), 1, 'new').ok).toBe(true)
  })

  it('keeps notes harmless and on one line', () => {
    send([
      ['a', '2026-01-01', 'level', 1, '=HYPERLINK("x")'],
      ['b', '2026-01-02', 'level', 1, 'one\r\ntwo'],
      ['c', '2026-01-03', 'level', 1, '  +1'],
    ])
    expect(w.lines('oil.csv').slice(1)).toEqual([
      `a,2026-01-01,level,1,"'=HYPERLINK(""x"")"`,
      'b,2026-01-02,level,1,one two',
      "c,2026-01-03,level,1,'+1",
    ])
  })

  it('refuses a list with anything it does not understand as a whole', () => {
    const bad: unknown[][] = [
      ['a', '29.12.2026', 'level', 1, ''],
      ['a', '2026-12-29', 'other', 1, ''],
      ['a', '2026-12-29', 'level', -1, ''],
      ['a', '2026-12-29', 'level', '1', ''],
      ['=a', '2026-12-29', 'level', 1, ''],
      ['a', '2026-12-29', 'level', 1, null],
      ['a', '2026-12-29', 'level', 1],
      ['b', '2026-12-29', 'level', 1, ''],
    ]
    for (const row of bad) expect(send([rows[0], row]).ok).toBe(false)
    expect(send(rows, 1.5).ok).toBe(false)
    expect(send(rows, 1, '').ok).toBe(false)
    expect(w.files.some((f) => f.name.startsWith('oil'))).toBe(false)
  })
})

describe('heating values from the app', () => {
  const at = Date.UTC(2026, 11, 28, 12)
  const send = (kind: string, rows: unknown[]) =>
    w.post({ key: w.properties.get('KEY'), kind, rows })

  beforeEach(() => w.setup())

  it('stores the heating rod by month', () => {
    const rows = [
      [at, 384, 52.3],
      [at + QUARTER, 0, null],
      [Date.UTC(2022, 6, 18), 750, 48],
    ]
    expect(send('rod', rows)).toEqual({ ok: true, stored: 3 })
    expect(w.lines('rod-2026-12.csv')).toEqual([
      'time_utc,rod_wh,water_c',
      '2026-12-28T12:00:00Z,384,52.3',
      '2026-12-28T12:15:00Z,0,',
    ])
    expect(w.lines('rod-2022-07.csv')).toHaveLength(2)
  })

  it('stores the running totals of the boiler by year', () => {
    const rows = [
      [at, 21034.5, 48211, 62.5],
      [at + 3_600_000, 21035, null, 60],
    ]
    expect(send('boiler', rows)).toEqual({ ok: true, stored: 2 })
    expect(w.lines('boiler-2026.csv')).toEqual([
      'time_utc,burner_hours,burner_starts,boiler_c',
      '2026-12-28T12:00:00Z,21034.5,48211,62.5',
      '2026-12-28T13:00:00Z,21035,,60',
    ])
  })
})

describe('weather and data use from the app', () => {
  const at = Date.UTC(2027, 0, 1, 12)
  const send = (kind: string, rows: unknown[]) =>
    w.post({ key: w.properties.get('KEY'), kind, rows })

  beforeEach(() => w.setup())

  it('stores the weather by month', () => {
    const rows = [
      [at, 3.5, 20.5, 4, 0],
      [at + QUARTER, 6, null, null, 1],
    ]
    expect(send('weather', rows)).toEqual({ ok: true, stored: 2 })
    expect(w.lines('weather-2027-01.csv')).toEqual([
      'time_utc,wind_m_s,light_klx,temperature_c,rain',
      '2027-01-01T12:00:00Z,3.5,20.5,4,0',
      '2027-01-01T12:15:00Z,6,,,1',
    ])
  })

  it('stores a row for every device at the same time, once', () => {
    const rows = [
      [at, 'total', 5000, ''],
      [at, '0a1b2c3d', 3000, 'Tablet, old + "TV"'],
      [at, 'ffffffff', 2000, '=1+1'],
    ]
    expect(send('usage', rows)).toEqual({ ok: true, stored: 3 })
    const lines = [
      'time_utc,device,bytes,names',
      '2027-01-01T12:00:00Z,0a1b2c3d,3000,"Tablet, old + ""TV"""',
      "2027-01-01T12:00:00Z,ffffffff,2000,'=1+1",
      '2027-01-01T12:00:00Z,total,5000,',
    ]
    expect(w.lines('data-use-2027-01.csv')).toEqual(lines)
    expect(send('usage', rows).ok).toBe(true)
    expect(w.lines('data-use-2027-01.csv')).toEqual(lines)
    expect(send('usage', [[at + QUARTER, 'total', 10, '']]).ok).toBe(true)
    expect(w.lines('data-use-2027-01.csv')).toEqual([
      ...lines,
      '2027-01-01T12:15:00Z,total,10,',
    ])
  })

  it('refuses data use it does not understand, such as a hardware address', () => {
    const bad = [
      [at, 'AABBCCDDEEFF', 1, ''],
      [at, 'total', null, ''],
      [at, 'total', -1, ''],
      [at, 'total', 1, null],
      [at, 'total', 1],
    ]
    for (const row of bad) expect(send('usage', [row]).ok).toBe(false)
    expect(w.files.some((f) => f.name.startsWith('data-use'))).toBe(false)
  })
})

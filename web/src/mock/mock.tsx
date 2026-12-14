/* Browser preview only. This module is imported exclusively behind the
   compile-time __MOCK__ flag and is not part of production builds. It mimics
   server/callbacks.lua closely enough to exercise every UI state. */
import { useState } from 'react'
import type {
  ChartDay, Dashboard, HistoryItem, HistoryStatusFilter, Job, NuiContract, NuiEvent, PayKind, PayResult, Range, RowStatus,
} from '../types'

export const SCENARIOS = {
  multiple: 'Multiple jobs (off duty)',
  onduty: 'On duty',
  offduty: 'Off duty, one job active',
  none: 'No jobs',
  one: 'One job',
  ten: 'Ten jobs',
  dberror: 'Database unavailable',
  failed: 'Failed paycheck',
  removed: 'Job removed while open',
  loaderror: 'App fails to load',
} as const
export type Scenario = keyof typeof SCENARIOS

const params = new URLSearchParams(window.location.search)
let scenario: Scenario = (params.get('scenario') as Scenario) in SCENARIOS ? (params.get('scenario') as Scenario) : 'multiple'

const DAY = 86400
const nowS = () => Math.floor(Date.now() / 1000)
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

/* ---------------- catalogue ---------------- */

type Def = { name: string; label: string; icon: string; grades: { name: string; pay: number }[]; type?: string }
const CATALOG: Def[] = [
  { name: 'mechanic', label: 'Mechanic', icon: 'mechanic', grades: [{ name: 'Apprentice', pay: 180 }, { name: 'Mechanic', pay: 260 }, { name: 'Lead Mechanic', pay: 340 }] },
  { name: 'taxi', label: 'Downtown Cab Co.', icon: 'taxi', grades: [{ name: 'Driver', pay: 150 }, { name: 'Senior Driver', pay: 210 }] },
  { name: 'police', label: 'Police Department', icon: 'police', type: 'leo', grades: [{ name: 'Cadet', pay: 250 }, { name: 'Officer', pay: 350 }, { name: 'Sergeant', pay: 450 }] },
  { name: 'ambulance', label: 'Emergency Medical', icon: 'medical', type: 'ems', grades: [{ name: 'Trainee', pay: 240 }, { name: 'Paramedic', pay: 340 }] },
  { name: 'burgershot', label: 'Burger Shack', icon: 'restaurant', grades: [{ name: 'Crew', pay: 120 }, { name: 'Shift Lead', pay: 170 }] },
  { name: 'government', label: 'City Hall', icon: 'government', grades: [{ name: 'Clerk', pay: 200 }, { name: 'Secretary', pay: 300 }] },
  { name: 'trucker', label: 'Freight Logistics', icon: 'truck', grades: [{ name: 'Driver', pay: 190 }] },
  { name: 'reporter', label: 'Weazel Desk', icon: 'media', grades: [{ name: 'Reporter', pay: 170 }] },
  { name: 'lawyer', label: 'Legal Aid Office', icon: 'legal', grades: [{ name: 'Associate', pay: 260 }] },
  { name: 'vineyard', label: 'Vineyard Farms', icon: 'farm', grades: [{ name: 'Picker', pay: 110 }] },
]

/* ---------------- mutable mock state ---------------- */

interface Member { name: string; grade: number }
interface S {
  members: Member[]
  active: string | null
  onDuty: boolean
  sessionStart: number | null
  nextPayAt: number
  interval: number
  history: HistoryItem[]
  lastResult: PayResult | null
  database: boolean
  failNext: boolean
  resignEnabled: boolean
  timer: number | null
  removeTimer: number | null
}

let s: S = init()

function seedHistory(members: Member[], withFailures: boolean): HistoryItem[] {
  const out: HistoryItem[] = []
  const now = nowS()
  let id = 1000
  const amounts = [0.6, 1.1, 0.4, 1.4, 0.9, 1.6, 1.0, 0.7, 1.2, 0.5]
  for (let day = 9; day >= 0; day--) {
    const count = day === 0 ? 3 : Math.round(3 + amounts[day] * 4)
    for (let k = 0; k < count; k++) {
      const at = now - day * DAY - (count - k) * 1700 - 600
      const m = members.length ? members[(day + k) % members.length] : null
      const on = m && k % 3 !== 2
      const def = m ? CATALOG.find((c) => c.name === m.name)! : null
      const kind: PayKind = on ? 'on_duty' : 'off_duty'
      out.push({
        id: id++, job: on && def ? def.name : 'unemployed', label: on && def ? def.label : 'Unemployed',
        grade: m?.grade ?? 0, kind, engine: 'neon', amount: on && def ? def.grades[m!.grade].pay : 200,
        account: 'bank', funding: 'government', status: 'settled', at,
      })
    }
  }
  if (withFailures) {
    out.push({ id: id++, job: 'mechanic', label: 'Mechanic', grade: 1, kind: 'on_duty', engine: 'neon', amount: 260, account: 'bank', funding: 'society', status: 'failed', at: now - 3 * 3600 })
    out.push({ id: id++, job: 'unemployed', label: 'Unemployed', grade: 0, kind: 'off_duty', engine: 'neon', amount: 200, account: 'bank', funding: 'government', status: 'unknown', at: now - 26 * 3600 })
  }
  return out.sort((a, b) => b.at - a.at)
}

function init(): S {
  const pick = (names: string[], grades: number[]) => names.map((n, i) => ({ name: n, grade: grades[i] ?? 0 }))
  let members: Member[] = []
  let active: string | null = null
  let onDuty = false
  switch (scenario) {
    case 'none': case 'loaderror': break
    case 'one': members = pick(['mechanic'], [1]); active = 'mechanic'; break
    case 'ten': members = CATALOG.map((c) => ({ name: c.name, grade: 0 })); active = 'police'; break
    case 'onduty': members = pick(['mechanic', 'taxi', 'burgershot'], [2, 0, 1]); active = 'mechanic'; onDuty = true; break
    case 'offduty': members = pick(['taxi', 'mechanic'], [1, 1]); active = 'taxi'; break
    default: members = pick(['mechanic', 'taxi', 'police'], [1, 0, 1]); active = 'mechanic'
  }
  const interval = 7 * 60
  const now = nowS()
  return {
    members, active, onDuty,
    sessionStart: onDuty ? now - 47 * 60 : null,
    nextPayAt: now + (scenario === 'failed' ? 12 : 4 * 60 + 21),
    interval,
    history: seedHistory(members, scenario === 'failed'),
    lastResult: null,
    database: scenario !== 'dberror',
    failNext: scenario === 'failed',
    resignEnabled: true,
    timer: null,
    removeTimer: null,
  }
}

/* ---------------- derived dashboard ---------------- */

function defOf(name: string) { return CATALOG.find((c) => c.name === name)! }

function jobs(): Job[] {
  const settled = s.history.filter((h) => h.status === 'settled')
  const list = s.members.map((m): Job => {
    const def = defOf(m.name)
    const g = def.grades[m.grade]
    const mine = settled.filter((h) => h.job === m.name)
    return {
      name: m.name, label: def.label, type: def.type, grade: m.grade, gradeName: g.name, gradeValid: true,
      payment: g.pay, isboss: false, icon: def.icon, active: s.active === m.name, onDuty: s.active === m.name && s.onDuty,
      excluded: m.name === 'police' || m.name === 'ambulance', intervalMinutes: s.interval / 60,
      dutySeconds: 3600 * (m.grade + 2) + 1260, earned: mine.reduce((a, h) => a + h.amount, 0), paychecks: mine.length,
      canResign: s.resignEnabled && !(s.active === m.name && s.onDuty),
    }
  })
  return list.sort((a, b) => (a.active === b.active ? a.label.localeCompare(b.label) : a.active ? -1 : 1))
}

function stats(now: number) {
  const settled = s.history.filter((h) => h.status === 'settled')
  const today = Math.floor(now / DAY)
  const dayOf = (ts: number) => Math.floor(ts / DAY)
  const weekday = (dn: number) => ((dn + 3) % 7) + 1
  const weekStart = today - (weekday(today) - 1)
  const sum = (f: (h: HistoryItem) => boolean) => settled.filter(f).reduce((a, h) => a + h.amount, 0)
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
  const chart: ChartDay[] = []
  for (let dn = today - 6; dn <= today; dn++) {
    chart.push({ day: dn, label: days[weekday(dn) - 1], amount: sum((h) => dayOf(h.at) === dn), today: dn === today })
  }
  const by = new Map<string, { job: string; label: string; total: number; count: number }>()
  for (const h of settled) {
    const e = by.get(h.job) ?? { job: h.job, label: h.label, total: 0, count: 0 }
    e.total += h.amount; e.count++
    by.set(h.job, e)
  }
  const monthStart = dayOf(Date.UTC(new Date(now * 1000).getUTCFullYear(), new Date(now * 1000).getUTCMonth(), 1) / 1000)
  return {
    today: sum((h) => dayOf(h.at) === today),
    yesterday: sum((h) => dayOf(h.at) === today - 1),
    thisWeek: sum((h) => dayOf(h.at) >= weekStart),
    lastWeek: sum((h) => dayOf(h.at) >= weekStart - 7 && dayOf(h.at) < weekStart),
    thisMonth: sum((h) => dayOf(h.at) >= monthStart),
    allTime: sum(() => true),
    paychecks: settled.length,
    onDuty: sum((h) => h.kind === 'on_duty'),
    offDuty: sum((h) => h.kind === 'off_duty'),
    framework: 0,
    chart,
    byJob: [...by.values()].sort((a, b) => b.total - a.total),
    recent: settled.slice(0, 25).map((h) => ({ id: h.id, job: h.job, label: h.label, kind: h.kind, amount: h.amount, at: h.at })),
    timezone: 'UTC',
  }
}

function dashboard(): Dashboard {
  const now = nowS()
  const list = jobs()
  const active = s.active ? list.find((j) => j.name === s.active) : undefined
  const excluded = !!active?.excluded && s.onDuty
  const salary = s.onDuty && active && !excluded ? active.payment : 200
  return {
    app: { name: 'Employment', subtitle: 'Los Santos Labor Office' },
    locale: {},
    currency: { symbol: '$', locale: 'en-US' },
    serverNow: now,
    reporting: { utcOffsetMinutes: 0, timezone: 'UTC', weekStartsOn: 1 },
    maxJobs: 10,
    jobs: list,
    active: active ? { name: active.name, label: active.label, grade: active.grade, gradeName: active.gradeName, onDuty: s.onDuty } : null,
    onDuty: s.onDuty,
    payroll: {
      engine: 'managed', status: 'active', timing: 'exact', suspended: false, account: 'bank', offDutyEnabled: true, offDutyAmount: 200,
      nextPayAt: s.nextPayAt, cycleStartedAt: s.nextPayAt - s.interval, lastResult: s.lastResult,
      intervalMinutes: s.interval / 60, intervalSeconds: s.interval, salary, salaryKind: s.onDuty && !excluded ? 'on_duty' : 'off_duty', excluded,
      minDutySeconds: 120, basis: 'settlement',
    },
    stats: s.database ? stats(now) : null,
    duty: { totalSeconds: 3600 * 31, sessionStartedAt: s.onDuty ? s.sessionStart : null },
    database: s.database,
  }
}

function push() {
  window.postMessage({ action: 'dashboard', data: dashboard() }, '*')
}

/* ---------------- payroll simulation ---------------- */

function schedule() {
  if (s.timer) window.clearTimeout(s.timer)
  const ms = Math.max(0, (s.nextPayAt - nowS()) * 1000) + 2200 // server processes ~2 s after due
  s.timer = window.setTimeout(settle, ms)
}

function settle() {
  const now = nowS()
  const list = jobs()
  const active = list.find((j) => j.active)
  const on = s.onDuty && active && !active.excluded
  const amount = on ? active!.payment : 200
  const kind: PayKind = on ? 'on_duty' : 'off_duty'
  const status: RowStatus = s.failNext ? 'failed' : 'settled'
  s.history.unshift({
    id: Math.max(0, ...s.history.map((h) => h.id)) + 1, job: on ? active!.name : 'unemployed', label: on ? active!.label : 'Unemployed',
    grade: active?.grade ?? 0, kind, engine: 'neon', amount, account: 'bank', funding: 'government', status, at: now,
  })
  s.lastResult = { status: status === 'settled' ? 'settled' : 'failed', kind, amount, job: on ? active!.label : undefined, dueAt: s.nextPayAt, at: now }
  s.failNext = false
  s.nextPayAt = s.nextPayAt + s.interval
  if (s.nextPayAt <= now) s.nextPayAt = now + s.interval
  push()
  schedule()
}

let started = false
function start() {
  if (started) return
  started = true
  schedule()
  if (scenario === 'removed') {
    s.removeTimer = window.setTimeout(() => {
      s.members = s.members.filter((m) => m.name !== 'taxi')
      push()
    }, 8000)
  }
}

/* ---------------- NUI handler ---------------- */

const ok = <T extends object>(extra: T) => ({ ok: true, ...extra })
const fail = (message: string, code?: string) => ({ ok: false, message, code })

export async function mockNui<E extends NuiEvent>(event: E, data: NuiContract[E]['req']): Promise<NuiContract[E]['res']> {
  await sleep(event === 'getDashboard' ? 450 : 350)
  const res = handle(event, data as never)
  return res as NuiContract[E]['res']
}

function handle(event: NuiEvent, data: Record<string, unknown>): unknown {
  if (scenario === 'loaderror' && event === 'getDashboard') return fail('Your character is not loaded yet.')
  if (!s.database && event !== 'getDashboard' && event !== 'appClosed') {
    return fail('Employment records are temporarily unavailable.', 'database')
  }
  switch (event) {
    case 'getDashboard':
      start()
      return ok({ dashboard: dashboard() })
    case 'clockIn': {
      const m = s.members.find((x) => x.name === data.job)
      if (!m) return fail('You are not employed in that job.')
      if (s.active === m.name && s.onDuty) return fail(`You are already on duty as ${defOf(m.name).label}.`)
      if (m.name === 'lawyer') return fail('You must be at Legal Aid Office to clock in.')
      s.active = m.name; s.onDuty = true; s.sessionStart = nowS()
      // The pay cycle is never reset by duty or job changes (server semantics).
      return ok({ message: `Clocked in as ${defOf(m.name).label}.`, dashboard: dashboard() })
    }
    case 'clockOut': {
      if (!s.onDuty) return fail('You are not on duty.')
      const label = s.active ? defOf(s.active).label : ''
      s.onDuty = false; s.sessionStart = null
      return ok({ message: `Clocked out of ${label}.`, dashboard: dashboard() })
    }
    case 'setActive': {
      const m = s.members.find((x) => x.name === data.job)
      if (!m) return fail('You are not employed in that job.')
      s.active = m.name; s.onDuty = false; s.sessionStart = null
      return ok({ message: `Active job set to ${defOf(m.name).label}.`, dashboard: dashboard() })
    }
    case 'resign': {
      const m = s.members.find((x) => x.name === data.job)
      if (!m) return fail('You are not employed in that job.')
      if (s.active === m.name && s.onDuty) return fail('Clock out before resigning.')
      s.members = s.members.filter((x) => x !== m)
      if (s.active === m.name) s.active = s.members[0]?.name ?? null
      return ok({ message: `You resigned from ${defOf(m.name).label}.`, dashboard: dashboard() })
    }
    case 'getJob': {
      const m = s.members.find((x) => x.name === data.job)
      if (!m) return fail('You are not employed in that job.', 'not_member')
      const j = jobs().find((x) => x.name === m.name)!
      const settled = s.history.filter((h) => h.status === 'settled' && h.job === m.name)
      const blocked = m.name === 'lawyer'
      const onDutyHere = s.active === m.name && s.onDuty
      return ok({
        job: {
          name: m.name, earned: j.earned, paychecks: j.paychecks, lastPaidAt: settled[0]?.at ?? null,
          dutySeconds: j.dutySeconds, eligible: !blocked, eligibleReason: blocked ? 'You must be at Legal Aid Office to clock in.' : null,
          canResign: s.resignEnabled && !onDutyHere, resignReason: onDutyHere ? 'Clock out before resigning.' : null, resignEnabled: s.resignEnabled,
        },
      })
    }
    case 'getEarnings': {
      const range = (data.range as Range) ?? 'all'
      const items = inRange(s.history.filter((h) => h.status === 'settled'), range)
      const by = new Map<string, { job: string; label: string; total: number; count: number }>()
      for (const h of items) {
        const e = by.get(h.job) ?? { job: h.job, label: h.label, total: 0, count: 0 }
        e.total += h.amount; e.count++
        by.set(h.job, e)
      }
      const sum = (k?: PayKind) => items.filter((h) => !k || h.kind === k).reduce((a, h) => a + h.amount, 0)
      return ok({
        earnings: {
          range, total: sum(), count: items.length, onDuty: sum('on_duty'), offDuty: sum('off_duty'), framework: sum('framework'),
          byJob: [...by.values()].sort((a, b) => b.total - a.total),
        },
      })
    }
    case 'getHistory': {
      const page = Math.max(1, Number(data.page) || 1)
      const status = (data.status as HistoryStatusFilter) ?? 'all'
      let items = inRange(s.history, (data.range as Range) ?? 'all')
      if (status === 'settled') items = items.filter((h) => h.status === 'settled')
      if (status === 'failed') items = items.filter((h) => h.status === 'failed')
      if (status === 'pending') items = items.filter((h) => h.status === 'pending' || h.status === 'unknown')
      const size = 20
      return ok({
        history: {
          items: items.slice((page - 1) * size, page * size), page, pageSize: size, total: items.length,
          hasMore: page * size < items.length, range: data.range, status,
        },
      })
    }
    case 'appClosed':
      return ok({})
  }
  return fail('unknown event')
}

function inRange(items: HistoryItem[], range: Range): HistoryItem[] {
  const now = nowS()
  const today = Math.floor(now / DAY) * DAY
  const from: Partial<Record<Range, number>> = {
    today, yesterday: today - DAY, '7d': today - 6 * DAY, '30d': today - 29 * DAY,
    week: today - (((Math.floor(now / DAY) + 3) % 7) * DAY), month: Date.UTC(new Date().getUTCFullYear(), new Date().getUTCMonth(), 1) / 1000,
  }
  const f = from[range]
  if (f === undefined) return items
  return items.filter((h) => h.at >= f && (range !== 'yesterday' || h.at < today))
}

/* ---------------- dev panel ---------------- */

export function DevPanel({ onChange }: { onChange: () => void }) {
  const [value, setValue] = useState<Scenario>(scenario)
  const [theme, setTheme] = useState(document.body.getAttribute('data-theme') ?? 'dark')
  return (
    <div className="dev-panel">
      <b>Mock</b>
      <select
        value={value}
        onChange={(e) => {
          const next = e.target.value as Scenario
          scenario = next
          if (s.timer) window.clearTimeout(s.timer)
          if (s.removeTimer) window.clearTimeout(s.removeTimer)
          s = init()
          started = false
          setValue(next)
          const url = new URL(window.location.href)
          url.searchParams.set('scenario', next)
          window.history.replaceState(null, '', url)
          onChange()
        }}
      >
        {Object.entries(SCENARIOS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
      </select>
      <button
        type="button"
        onClick={() => {
          const next = theme === 'dark' ? 'light' : 'dark'
          document.body.setAttribute('data-theme', next)
          setTheme(next)
        }}
      >
        {theme === 'dark' ? 'Light' : 'Dark'}
      </button>
      <button type="button" onClick={() => { s.nextPayAt = nowS() + 5; schedule(); push() }}>Pay in 5s</button>
    </div>
  )
}

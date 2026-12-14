/* Data contracts between the Lua server (server/sync.lua, server/stats.lua,
   server/callbacks.lua) and the UI. All money values are whole dollars, all
   timestamps are UTC unix seconds produced by the server. */

export type Locale = Record<string, string | string[] | undefined> & { days?: string[] }

export interface Currency {
  symbol: string
  locale: string
}

export interface Job {
  name: string
  label: string
  type?: string
  grade: number
  gradeName: string
  gradeValid: boolean
  payment: number
  isboss: boolean
  icon: string
  active: boolean
  onDuty: boolean
  excluded: boolean
  intervalMinutes: number
  dutySeconds: number
  earned: number
  paychecks: number
  canResign: boolean
}

export interface ActiveJob {
  name: string
  label: string
  grade: number
  gradeName: string
  onDuty: boolean
}

export type PayStatus = 'settled' | 'failed' | 'skipped' | 'unknown' | 'none'
export type PayKind = 'on_duty' | 'off_duty' | 'framework' | 'none'

export interface PayResult {
  status: PayStatus
  kind: PayKind
  amount: number
  job?: string
  reason?: string
  dueAt: number
  at: number
}

/** Payroll ownership mode configured on the server. */
export type PayrollMode = 'disabled' | 'observe' | 'managed'
/** Effective state: managed mode pays only when 'active'. */
export type PayrollStatus = 'disabled' | 'observe' | 'awaiting_activation' | 'blocked' | 'suspended' | 'active'
/** exact = server cycle; estimated = inferred from observed framework paychecks; unknown = no timing. */
export type PayTiming = 'exact' | 'estimated' | 'unknown'

export interface Payroll {
  engine: PayrollMode
  status: PayrollStatus
  timing: PayTiming
  suspended: boolean
  account: string
  offDutyEnabled: boolean
  offDutyAmount: number
  nextPayAt?: number | null
  cycleStartedAt?: number | null
  lastResult?: PayResult | null
  intervalMinutes: number
  intervalSeconds: number
  salary: number
  salaryKind: PayKind
  excluded: boolean
  /** Seconds on duty in the active job required per cycle for on-duty salary (managed). */
  minDutySeconds: number
  basis: 'settlement' | 'prorated'
}

export interface ChartDay {
  day: number
  label: string
  amount: number
  today: boolean
}

export interface JobEarning {
  job: string
  label: string
  total: number
  count: number
}

export interface RecentPaycheck {
  id: number
  job: string
  label: string
  kind: PayKind
  amount: number
  at: number
}

export interface Stats {
  today: number
  yesterday: number
  thisWeek: number
  lastWeek: number
  thisMonth: number
  allTime: number
  paychecks: number
  onDuty: number
  offDuty: number
  framework: number
  dutySeconds?: number
  dutyByJob?: Record<string, number>
  chart: ChartDay[]
  byJob: JobEarning[]
  recent: RecentPaycheck[]
  timezone: string
}

export interface Dashboard {
  app: { name: string; subtitle: string }
  locale: Locale
  currency: Currency
  serverNow: number
  reporting: { utcOffsetMinutes: number; timezone: string; weekStartsOn: number }
  maxJobs: number
  jobs: Job[]
  active: ActiveJob | null
  onDuty: boolean
  payroll: Payroll
  stats: Stats | null
  duty: { totalSeconds: number; sessionStartedAt?: number | null }
  database: boolean
}

export type Range = 'today' | 'yesterday' | 'week' | 'last_week' | 'month' | '7d' | '30d' | 'all'
export type HistoryStatusFilter = 'all' | 'settled' | 'failed' | 'pending'
export type RowStatus = 'reserved' | 'paying' | 'pending' | 'settled' | 'failed' | 'skipped' | 'unknown'

export interface RangeEarnings {
  range: Range
  total: number
  count: number
  onDuty: number
  offDuty: number
  framework: number
  byJob: JobEarning[]
}

export interface HistoryItem {
  id: number
  job: string
  label: string
  grade: number
  kind: PayKind
  engine: string
  amount: number
  account: string
  funding: string
  status: RowStatus
  reason?: string | null
  at: number
}

export interface HistoryPage {
  items: HistoryItem[]
  page: number
  pageSize: number
  total: number
  hasMore: boolean
  range: Range
  status: HistoryStatusFilter
}

export interface JobDetail {
  name: string
  earned: number
  paychecks: number
  lastPaidAt?: number | null
  dutySeconds: number
  eligible: boolean
  eligibleReason?: string | null
  canResign: boolean
  resignReason?: string | null
  resignEnabled: boolean
}

/* ---------- NUI request / response contracts ---------- */

export interface BaseResponse {
  ok: boolean
  message?: string
  code?: 'database' | 'network' | 'not_member' | string
}

export interface DashboardResponse extends BaseResponse { dashboard?: Dashboard }
export interface ActionResponse extends BaseResponse { dashboard?: Dashboard }
export interface JobResponse extends BaseResponse { job?: JobDetail }
export interface EarningsResponse extends BaseResponse { earnings?: RangeEarnings }
export interface HistoryResponse extends BaseResponse { history?: HistoryPage }

export interface NuiContract {
  getDashboard: { req: Record<string, never>; res: DashboardResponse }
  clockIn: { req: { job: string }; res: ActionResponse }
  clockOut: { req: Record<string, never>; res: ActionResponse }
  setActive: { req: { job: string }; res: ActionResponse }
  resign: { req: { job: string }; res: ActionResponse }
  getJob: { req: { job: string }; res: JobResponse }
  getEarnings: { req: { range: Range }; res: EarningsResponse }
  getHistory: { req: { page: number; range: Range; status: HistoryStatusFilter }; res: HistoryResponse }
  appClosed: { req: Record<string, never>; res: BaseResponse }
}

export type NuiEvent = keyof NuiContract

/* Messages pushed with SendCustomAppMessage({ action, data }). */
export interface PushContract {
  dashboard: Dashboard
  reload: boolean
}

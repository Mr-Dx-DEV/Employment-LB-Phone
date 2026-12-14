import type { Currency, PayKind } from './types'
import { t } from './i18n'

let currency: Currency = { symbol: '$', locale: 'en-US' }
let utcOffsetMinutes = 0

export function setFormatContext(c: Currency | undefined, offsetMinutes: number | undefined) {
  if (c) currency = c
  if (typeof offsetMinutes === 'number') utcOffsetMinutes = offsetMinutes
}

const fmtCache = new Map<string, Intl.NumberFormat>()
function numberFormat(): Intl.NumberFormat {
  let f = fmtCache.get(currency.locale)
  if (!f) {
    try {
      f = new Intl.NumberFormat(currency.locale, { maximumFractionDigits: 0 })
    } catch {
      f = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
    }
    fmtCache.set(currency.locale, f)
  }
  return f
}

export function money(amount: number): string {
  const sign = amount < 0 ? '-' : ''
  return `${sign}${currency.symbol}${numberFormat().format(Math.abs(Math.round(amount)))}`
}

/** Short money for chart tooltips and tight spaces: $1.2k, $3.4M. */
export function compactMoney(amount: number): string {
  const abs = Math.abs(amount)
  const sym = currency.symbol
  if (abs >= 1_000_000) return `${sym}${(amount / 1_000_000).toFixed(1).replace(/\.0$/, '')}M`
  if (abs >= 10_000) return `${sym}${(amount / 1_000).toFixed(1).replace(/\.0$/, '')}k`
  return money(amount)
}

export function clock(seconds: number): string {
  const s = Math.max(0, Math.floor(seconds))
  const m = Math.floor(s / 60)
  const r = s % 60
  return `${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}`
}

export function duration(seconds: number): string {
  const h = Math.floor(seconds / 3600)
  const m = Math.floor((seconds % 3600) / 60)
  return h > 0 ? `${h}${t('hours_short')} ${m}${t('minutes_short')}` : `${m}${t('minutes_short')}`
}

/* Dates are shown in the server's reporting timezone (ServerConfig.Reporting),
   so the app agrees with the statistics' day boundaries. */
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

function local(ts: number): Date {
  return new Date((ts + utcOffsetMinutes * 60) * 1000)
}

export function dayNumber(ts: number): number {
  return Math.floor((ts + utcOffsetMinutes * 60) / 86400)
}

export function timeOfDay(ts: number): string {
  const d = local(ts)
  return `${String(d.getUTCHours()).padStart(2, '0')}:${String(d.getUTCMinutes()).padStart(2, '0')}`
}

export function shortDate(ts: number): string {
  const d = local(ts)
  return `${MONTHS[d.getUTCMonth()]} ${d.getUTCDate()}`
}

/** "Today", "Yesterday" or "Mar 4" relative to the server's now. */
export function dayLabel(ts: number, nowTs: number): string {
  const diff = dayNumber(nowTs) - dayNumber(ts)
  if (diff === 0) return t('today')
  if (diff === 1) return t('yesterday')
  return shortDate(ts)
}

export function dateTime(ts: number, nowTs: number): string {
  return `${dayLabel(ts, nowTs)}, ${timeOfDay(ts)}`
}

export function kindLabel(kind: PayKind): string {
  if (kind === 'on_duty') return t('type_on_duty')
  if (kind === 'off_duty') return t('type_off_duty')
  if (kind === 'framework') return t('type_framework')
  return ''
}

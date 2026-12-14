import { useEffect, useState } from 'react'
import type { ChartDay, Payroll } from './types'
import { clock, compactMoney, money } from './format'
import { t } from './i18n'

/* ---------------- Paycheck countdown model ---------------- */

export type CountdownState = 'counting' | 'processing' | 'syncing' | 'unknown' | 'paused' | 'inactive'

export interface Countdown {
  state: CountdownState
  remaining: number
  progress: number // 0..1, elapsed share of the cycle
  estimated: boolean // observe mode: inferred from framework paychecks, not a server cycle
}

const idle = (state: CountdownState): Countdown => ({ state, remaining: 0, progress: 0, estimated: false })

/**
 * Interpolates the server's nextPayAt / cycleStartedAt against the
 * server-synchronised local clock. Reaching zero only means "the server is
 * due to process the cycle"; the outcome is shown when the server reports it.
 * Observe mode never shows a fabricated time: 'unknown' until the server has
 * observed a framework paycheck, then an explicitly estimated countdown.
 */
export function countdown(p: Payroll | undefined, now: number): Countdown {
  if (!p || p.engine === 'disabled') return idle('inactive')
  if (p.status === 'suspended' || p.suspended) return idle('paused')
  if (p.engine === 'managed' && p.status !== 'active') return idle('inactive')
  if (!p.nextPayAt) return idle(p.timing === 'unknown' && p.engine === 'observe' ? 'unknown' : 'syncing')
  const estimated = p.timing === 'estimated'
  const interval = Math.max(60, p.intervalSeconds || p.intervalMinutes * 60)
  let next = p.nextPayAt
  let start = p.cycleStartedAt ?? next - interval
  // An estimate rolls over to the next interval on its own after a short
  // "processing" moment: the framework pays on a fixed timer, and no push
  // arrives when this player gets nothing (e.g. off duty).
  if (estimated && now - next > 5) {
    next += Math.ceil((now - next) / interval) * interval
    start = next - interval
  }
  const remaining = next - now
  if (remaining <= 0) return { state: 'processing', remaining: 0, progress: 1, estimated }
  const total = Math.max(1, next - start)
  const progress = Math.min(1, Math.max(0, 1 - remaining / total))
  return { state: 'counting', remaining, progress, estimated }
}

/* ---------------- Circular progress ring ---------------- */

const R = 42
const C = 2 * Math.PI * R

export function PayRing({ cd, tone }: { cd: Countdown; tone: 'amber' | 'green' | 'muted' }) {
  const center =
    cd.state === 'counting' ? `${cd.estimated ? '~' : ''}${clock(cd.remaining)}`
      : cd.state === 'processing' ? null
        : '--:--'
  const label =
    cd.state === 'counting' ? t(cd.estimated ? 'next_pay_est' : 'next_pay')
      : cd.state === 'processing' ? t('processing')
        : cd.state === 'syncing' ? t('syncing')
          : cd.state === 'unknown' ? t('not_known')
            : cd.state === 'paused' ? t('paused')
              : t('next_pay')
  const offset = C * (1 - cd.progress)

  return (
    <div className={`ring ring-${tone} ring-${cd.state}`} role="timer" aria-label={`${label} ${center ?? ''}`}>
      <svg viewBox="0 0 100 100" aria-hidden="true">
        <circle className="ring-track" cx="50" cy="50" r={R} />
        {cd.state === 'processing' ? (
          <circle className="ring-spin" cx="50" cy="50" r={R} strokeDasharray={`${C * 0.22} ${C}`} />
        ) : (
          <circle
            className="ring-bar"
            cx="50"
            cy="50"
            r={R}
            strokeDasharray={C}
            strokeDashoffset={offset}
            transform="rotate(-90 50 50)"
          />
        )}
      </svg>
      <div className="ring-center">
        {center !== null ? <span className="ring-time num">{center}</span> : <span className="ring-dots"><i /><i /><i /></span>}
        <span className="ring-label">{label}</span>
      </div>
    </div>
  )
}

/* ---------------- 7-day bar chart ---------------- */

export function BarChart({ days }: { days: ChartDay[] }) {
  const [tip, setTip] = useState<number | null>(null)

  useEffect(() => {
    if (tip === null) return
    const id = window.setTimeout(() => setTip(null), 2500)
    return () => window.clearTimeout(id)
  }, [tip])

  const max = Math.max(0, ...days.map((d) => d.amount))

  return (
    <div className="chart" onClick={(e) => e.stopPropagation()}>
      {days.map((d, i) => {
        const pct = max > 0 ? d.amount / max : 0
        const zero = d.amount <= 0
        return (
          <button
            key={d.day}
            type="button"
            className={`chart-col${d.today ? ' is-today' : ''}${tip === i ? ' is-tip' : ''}`}
            onClick={() => setTip(tip === i ? null : i)}
            onMouseEnter={() => setTip(i)}
            onMouseLeave={() => setTip((cur) => (cur === i ? null : cur))}
            aria-label={`${d.label}: ${money(d.amount)}`}
          >
            <span className="chart-track">
              {tip === i && <span className="chart-tip num">{money(d.amount)}</span>}
              <span
                className={`chart-bar${zero ? ' is-zero' : ''}`}
                style={{
                  height: zero ? undefined : `${Math.max(6, pct * 100)}%`,
                  animationDelay: `${i * 45}ms`,
                }}
              />
            </span>
            <span className="chart-label">{d.label}</span>
          </button>
        )
      })}
      {max > 0 && <span className="chart-max num">{compactMoney(max)}</span>}
    </div>
  )
}

/* ---------------- Horizontal share bar (earnings breakdown) ---------------- */

export function ShareBar({ parts }: { parts: { key: string; value: number; className: string }[] }) {
  const total = parts.reduce((s, p) => s + p.value, 0)
  return (
    <div className="share-bar" aria-hidden="true">
      {total > 0
        ? parts.filter((p) => p.value > 0).map((p) => (
            <span key={p.key} className={p.className} style={{ flexGrow: p.value }} />
          ))
        : <span className="share-empty" />}
    </div>
  )
}

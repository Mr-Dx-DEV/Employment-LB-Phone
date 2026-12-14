import type { Dashboard, Job } from '../types'
import { BarChart, PayRing, countdown } from '../charts'
import { money, duration } from '../format'
import { Icon, JobIcon } from '../icons'
import { t } from '../i18n'
import { Button, Skel } from '../ui'

export interface HomeActions {
  pending: string | null
  clockIn: (job: Job) => void
  clockInPicker: () => void
  clockOut: () => void
  openJob: (job: Job) => void
  openEarnings: () => void
  openHistory: () => void
}

/* ---------------- Header ---------------- */

export function Header({ count, max }: { count: number; max: number }) {
  return (
    <header className="app-header">
      <div className="app-title">
        <span className="eyebrow">{t('subtitle')}</span>
        <h1>{t('title')}</h1>
      </div>
      <div className="capacity" aria-label={t('jobs_count', count, max)}>
        <span className="capacity-text num">
          <b>{count}</b> / {max} {t('jobs_word')}
        </span>
        <span className="capacity-bar">
          {Array.from({ length: max }, (_, i) => (
            <i key={i} className={i < count ? 'is-on' : ''} />
          ))}
        </span>
      </div>
    </header>
  )
}

/* ---------------- Duty status card ---------------- */

function DutyCard({ d, now, a }: { d: Dashboard; now: number; a: HomeActions }) {
  const p = d.payroll
  const onDuty = d.onDuty
  const hasJobs = d.jobs.length > 0
  const activeJob = d.active ? d.jobs.find((j) => j.name === d.active!.name) : undefined
  const cd = countdown(p, now)
  const tone = onDuty ? 'green' : 'amber'

  const salary = onDuty ? p.salary : p.offDutyEnabled ? p.offDutyAmount : p.salaryKind === 'off_duty' ? p.salary : 0
  const interval = p.intervalMinutes

  const inactive = p.engine === 'disabled' || (p.engine === 'managed' && (p.status === 'awaiting_activation' || p.status === 'blocked'))
  let helper: string
  if (inactive) helper = t('helper_inactive')
  else if (p.suspended || p.status === 'suspended') helper = t('helper_suspended')
  else if (!hasJobs && !onDuty) helper = t('helper_no_jobs')
  else if (onDuty && p.excluded) helper = t('helper_excluded')
  else if (onDuty && p.engine === 'managed' && p.minDutySeconds > 0) helper = t('helper_on_min', money(p.salary), interval, duration(p.minDutySeconds))
  else if (onDuty) helper = t('helper_on', money(p.salary), interval)
  else if (p.engine === 'observe') helper = t(p.timing === 'unknown' ? 'helper_observe_unknown' : 'helper_observe', interval)
  else if (p.offDutyEnabled) helper = t('helper_off', money(p.offDutyAmount), interval)
  else helper = t('helper_off_none')

  const title = onDuty && d.active ? t('status_on_title', d.active.gradeName) : t('status_off_title')
  const desc = d.active
    ? onDuty
      ? `${d.active.label} · ${t('lvl', d.active.grade)}`
      : `${t('active_employment')}: ${d.active.label} · ${d.active.gradeName === d.active.label ? t('lvl', d.active.grade) : d.active.gradeName}`
    : t('no_active')

  const busy = a.pending !== null
  let button
  if (onDuty) {
    button = (
      <Button variant="secondary" size="lg" block icon="logout" pending={a.pending === 'clockOut'} disabled={busy} onClick={a.clockOut}>
        {t('clock_out')}
      </Button>
    )
  } else if (!hasJobs) {
    button = <Button variant="secondary" size="lg" block icon="briefcase" disabled>{t('no_jobs_button')}</Button>
  } else {
    const single = d.jobs.length === 1 ? d.jobs[0] : null
    const target = single ?? null
    button = (
      <Button
        variant="amber"
        size="lg"
        block
        icon="login"
        pending={a.pending?.startsWith('clockIn:') ?? false}
        disabled={busy}
        onClick={() => (target ? a.clockIn(target) : a.clockInPicker())}
      >
        {target ? t('clock_in_as', target.label) : t('clock_in')}
      </Button>
    )
  }

  return (
    <section className={`card duty-card tone-${tone}`}>
      <div className="duty-top">
        <div className="duty-info">
          <span className={`badge badge-${tone}`}>
            <i className="badge-dot" />
            {onDuty ? t('on_duty') : t('off_duty')}
          </span>
          <h2 className="duty-title">{title}</h2>
          <p className="duty-desc">{desc}</p>
          {onDuty && d.duty.sessionStartedAt ? (
            <p className="duty-session num">
              <Icon name="clock" size="0.85rem" /> {duration(Math.max(0, now - d.duty.sessionStartedAt))}
            </p>
          ) : null}
        </div>
        <PayRing cd={cd} tone={cd.state === 'inactive' || cd.state === 'paused' ? 'muted' : tone} />
      </div>

      <div className="duty-tiles">
        <div className="tile">
          <span className="tile-label">{t('salary')}</span>
          <span className="tile-value num">{money(salary)}</span>
          <span className="tile-sub">{t('per_paycheck')}</span>
        </div>
        <div className="tile">
          <span className="tile-label">{t('pay_interval')}</span>
          <span className="tile-value num">{interval > 0 ? t('minutes_long', interval) : '—'}</span>
          <span className="tile-sub">{activeJob && onDuty ? activeJob.label : t('off_duty_salary')}</span>
        </div>
      </div>

      {button}
      <p className="duty-helper">{helper}</p>
    </section>
  )
}

/* ---------------- Earnings summary ---------------- */

function EarningsCard({ d, onOpen }: { d: Dashboard; onOpen: () => void }) {
  const s = d.stats
  return (
    <section
      className="card earnings-card is-tappable"
      role="button"
      tabIndex={0}
      onClick={onOpen}
      onKeyDown={(e) => { if (e.key === 'Enter') onOpen() }}
    >
      <div className="card-head">
        <h3>{t('earnings')}</h3>
        <span className="card-link">
          {t('last_7_days')} <Icon name="chevron" size="0.9rem" strokeWidth={2.2} />
        </span>
      </div>
      <div className="metrics">
        <div className="metric">
          <span className="metric-label">{t('today')}</span>
          <span className="metric-value num">{s ? money(s.today) : '—'}</span>
        </div>
        <div className="metric">
          <span className="metric-label">{t('this_week')}</span>
          <span className="metric-value num">{s ? money(s.thisWeek) : '—'}</span>
        </div>
        <div className="metric">
          <span className="metric-label">{t('all_time')}</span>
          <span className="metric-value num">{s ? money(s.allTime) : '—'}</span>
        </div>
      </div>
      {s ? <BarChart days={s.chart} /> : <div className="chart chart-empty" />}
    </section>
  )
}

/* ---------------- Jobs ---------------- */

function JobCard({ job, a }: { job: Job; a: HomeActions }) {
  const busy = a.pending !== null
  return (
    <div
      className={`job-card${job.active ? ' is-active' : ''}${job.onDuty ? ' is-onduty' : ''}`}
      role="button"
      tabIndex={0}
      onClick={() => a.openJob(job)}
      onKeyDown={(e) => { if (e.key === 'Enter') a.openJob(job) }}
    >
      <JobIcon icon={job.icon} />
      <div className="job-main">
        <div className="job-line">
          <span className="job-label">{job.label}</span>
          {job.onDuty ? (
            <span className="pill pill-green"><i className="badge-dot" />{t('on_duty')}</span>
          ) : job.active ? (
            <span className="pill pill-neutral">{t('active')}</span>
          ) : null}
        </div>
        <span className="job-grade">{job.gradeName} · {t('lvl', job.grade)}</span>
        <span className="job-salary num">
          <b>{money(job.payment)}</b> {t('per_check_short')}
        </span>
      </div>
      {job.onDuty ? (
        <Button size="sm" variant="secondary" pending={a.pending === 'clockOut'} disabled={busy} onClick={a.clockOut}>
          {t('clock_out')}
        </Button>
      ) : (
        <Button size="sm" variant={job.active ? 'amber' : 'secondary'} pending={a.pending === `clockIn:${job.name}`} disabled={busy || !job.gradeValid} onClick={() => a.clockIn(job)}>
          {t('clock_in')}
        </Button>
      )}
    </div>
  )
}

function JobsSection({ d, a }: { d: Dashboard; a: HomeActions }) {
  return (
    <section className="section">
      <div className="section-head">
        <h3>{t('your_jobs')}</h3>
        <span className="section-meta num">{d.jobs.length} / {d.maxJobs}</span>
      </div>
      {d.jobs.length === 0 ? (
        <div className="card empty-jobs">
          <div className="state-icon"><Icon name="briefcase" size="1.4rem" /></div>
          <div>
            <h4>{t('no_jobs_title')}</h4>
            <p>{t('no_jobs_text', d.maxJobs)}</p>
          </div>
        </div>
      ) : (
        <div className="job-list">
          {d.jobs.map((j) => <JobCard key={j.name} job={j} a={a} />)}
        </div>
      )}
    </section>
  )
}

/* ---------------- Screen ---------------- */

export function Home({ d, now, a }: { d: Dashboard; now: number; a: HomeActions }) {
  return (
    <div className="screen screen-home">
      <Header count={d.jobs.length} max={d.maxJobs} />
      {!d.database && (
        <div className="banner banner-warn"><Icon name="database" size="1rem" /> {t('db_banner')}</div>
      )}
      <DutyCard d={d} now={now} a={a} />
      <EarningsCard d={d} onOpen={a.openEarnings} />
      <JobsSection d={d} a={a} />
      <button type="button" className="card row-link" onClick={a.openHistory}>
        <span className="row-icon"><Icon name="receipt" size="1.15rem" /></span>
        <span className="row-text">
          <b>{t('history')}</b>
          <small>{d.stats ? t('paychecks_n', d.stats.paychecks) : '—'}</small>
        </span>
        <Icon name="chevron" size="1rem" strokeWidth={2.2} />
      </button>
      {d.payroll.offDutyEnabled && d.payroll.engine === 'managed' && (
        <p className="footnote">
          {t('offduty_note', money(d.payroll.offDutyAmount), d.payroll.intervalMinutes)}
        </p>
      )}
    </div>
  )
}

/* ---------------- Loading skeleton ---------------- */

export function HomeSkeleton() {
  return (
    <div className="screen screen-home" aria-busy="true" aria-label={t('loading')}>
      <Header count={0} max={10} />
      <section className="card duty-card">
        <div className="duty-top">
          <div className="duty-info">
            <Skel w="5.5rem" h="1.4rem" r="1rem" />
            <Skel w="10rem" h="1.25rem" className="mt" />
            <Skel w="12rem" h="0.8rem" className="mt" />
          </div>
          <Skel w="6.5rem" h="6.5rem" r="50%" />
        </div>
        <div className="duty-tiles">
          <div className="tile"><Skel w="60%" /><Skel w="80%" h="1.2rem" className="mt" /></div>
          <div className="tile"><Skel w="60%" /><Skel w="80%" h="1.2rem" className="mt" /></div>
        </div>
        <Skel h="3rem" r="0.9rem" />
      </section>
      <section className="card">
        <Skel w="6rem" h="1rem" />
        <div className="metrics">
          {[0, 1, 2].map((i) => <div className="metric" key={i}><Skel w="70%" /><Skel w="90%" h="1.1rem" className="mt" /></div>)}
        </div>
        <Skel h="5.5rem" r="0.6rem" />
      </section>
      {[0, 1].map((i) => (
        <div className="job-card" key={i}>
          <Skel w="2.75rem" h="2.75rem" r="0.8rem" />
          <div className="job-main"><Skel w="50%" /><Skel w="70%" h="0.75rem" className="mt" /></div>
        </div>
      ))}
    </div>
  )
}

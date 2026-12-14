import { useEffect, useRef, useState } from 'react'
import type { Dashboard, Job, JobDetail } from '../types'
import { dateTime, duration, money } from '../format'
import { Icon, JobIcon } from '../icons'
import { t } from '../i18n'
import { nui } from '../nui'
import { Button, Skel } from '../ui'

export function JobSheetBody({ job, d, now, pending, onClockIn, onClockOut, onSetActive, onResign }: {
  job: Job
  d: Dashboard
  now: number
  pending: string | null
  onClockIn: (job: Job) => void
  onClockOut: () => void
  onSetActive: (job: Job) => void
  onResign: (job: Job) => void
}) {
  const [detail, setDetail] = useState<JobDetail | null>(null)
  const [state, setState] = useState<'loading' | 'ready' | 'error'>('loading')
  const req = useRef(0)

  // Re-check eligibility when the job's state changes (duty, grade, active).
  const key = `${job.name}:${job.grade}:${job.onDuty}:${job.active}:${job.earned}`
  useEffect(() => {
    const id = ++req.current
    setState('loading')
    nui('getJob', { job: job.name })
      .then((res) => {
        if (id !== req.current) return
        if (res.ok && res.job) { setDetail(res.job); setState('ready') } else setState('error')
      })
      .catch(() => { if (id === req.current) setState('error') })
  }, [key, job.name])

  const busy = pending !== null
  const status = job.onDuty ? t('on_duty') : job.active ? t('active') : t('inactive')
  const statusTone = job.onDuty ? 'green' : job.active ? 'amber' : 'neutral'
  const earned = detail?.earned ?? job.earned
  const dutySeconds = detail?.dutySeconds ?? job.dutySeconds

  return (
    <div className="job-sheet">
      <div className="job-sheet-head">
        <JobIcon icon={job.icon} size="lg" />
        <div>
          <h2>{job.label}</h2>
          <p>{job.gradeName} · {t('lvl', job.grade)}</p>
        </div>
        <span className={`pill pill-${statusTone}`}>{job.onDuty && <i className="badge-dot" />}{status}</span>
      </div>

      <div className="tile-grid">
        <div className="tile">
          <span className="tile-label">{t('salary')}</span>
          <span className="tile-value num">{money(job.payment)}</span>
          <span className="tile-sub">{t('every_min', job.intervalMinutes)}</span>
        </div>
        <div className="tile">
          <span className="tile-label">{t('total_earned')}</span>
          <span className="tile-value num">{money(earned)}</span>
          <span className="tile-sub">
            {detail?.lastPaidAt ? t('last_paid', dateTime(detail.lastPaidAt, now)) : detail ? t('paychecks_n', detail.paychecks) : ' '}
          </span>
        </div>
        <div className="tile">
          <span className="tile-label">{t('duty_time')}</span>
          <span className="tile-value num">{duration(dutySeconds)}</span>
        </div>
        <div className="tile">
          <span className="tile-label">{t('clock_in_eligibility')}</span>
          {state === 'loading' && !detail ? (
            <Skel w="70%" h="1.1rem" className="mt" />
          ) : state === 'error' ? (
            <span className="tile-value tile-value-sm muted">—</span>
          ) : detail?.eligible ? (
            <span className="tile-value tile-value-sm ok"><Icon name="check" size="1rem" strokeWidth={2.4} /> {t('eligible')}</span>
          ) : (
            <span className="tile-value tile-value-sm bad"><Icon name="close" size="1rem" strokeWidth={2.4} /> {t('not_eligible_short')}</span>
          )}
        </div>
      </div>

      {detail && !detail.eligible && !job.onDuty && detail.eligibleReason && (
        <p className="sheet-note sheet-note-warn"><Icon name="info" size="0.95rem" /> {detail.eligibleReason}</p>
      )}
      {job.excluded && <p className="sheet-note"><Icon name="info" size="0.95rem" /> {t('helper_excluded')}</p>}

      <div className="sheet-actions">
        {job.onDuty ? (
          <Button variant="secondary" size="lg" block icon="logout" pending={pending === 'clockOut'} disabled={busy} onClick={onClockOut}>
            {t('clock_out')}
          </Button>
        ) : (
          <Button
            variant="green"
            size="lg"
            block
            icon="login"
            pending={pending === `clockIn:${job.name}`}
            disabled={busy || !job.gradeValid || (detail !== null && !detail.eligible)}
            onClick={() => onClockIn(job)}
          >
            {t('clock_in_as', job.label)}
          </Button>
        )}
        {!job.active && (
          <Button variant="ghost" block pending={pending === `setActive:${job.name}`} disabled={busy || !job.gradeValid} onClick={() => onSetActive(job)}>
            {t('set_active')}
          </Button>
        )}
        {detail?.resignEnabled && (
          <Button
            variant="danger"
            block
            icon="door"
            pending={pending === `resign:${job.name}`}
            disabled={busy || !detail.canResign}
            onClick={() => onResign(job)}
          >
            {t('resign')}
          </Button>
        )}
        {detail?.resignEnabled && !detail.canResign && detail.resignReason && (
          <p className="sheet-note">{detail.resignReason}</p>
        )}
      </div>
      {d.payroll.engine === 'observe' && <p className="footnote">{t('helper_observe', d.payroll.intervalMinutes)}</p>}
    </div>
  )
}

export function PickerBody({ d, pending, onPick }: { d: Dashboard; pending: string | null; onPick: (job: Job) => void }) {
  return (
    <div className="picker">
      <h2>{t('choose_job')}</h2>
      <p className="picker-text">{t('choose_job_text')}</p>
      <div className="job-list">
        {d.jobs.map((j) => (
          <button
            key={j.name}
            type="button"
            className={`job-card picker-row${j.active ? ' is-active' : ''}`}
            disabled={pending !== null || !j.gradeValid}
            onClick={() => onPick(j)}
          >
            <JobIcon icon={j.icon} />
            <div className="job-main">
              <div className="job-line">
                <span className="job-label">{j.label}</span>
                {j.active && <span className="pill pill-neutral">{t('active')}</span>}
              </div>
              <span className="job-grade">{j.gradeName} · {t('lvl', j.grade)}</span>
            </div>
            <span className="picker-pay num">{money(j.payment)}</span>
            <Icon name="chevron" size="1rem" strokeWidth={2.2} />
          </button>
        ))}
      </div>
    </div>
  )
}

import { useCallback, useEffect, useRef, useState } from 'react'
import type { Dashboard, Range, RangeEarnings } from '../types'
import { BarChart, ShareBar } from '../charts'
import { dateTime, kindLabel, money } from '../format'
import { Icon, JobIcon } from '../icons'
import { t } from '../i18n'
import { nui } from '../nui'
import { Chips, EmptyState, ErrorState, ScreenHeader, Skel } from '../ui'

const RANGES: Range[] = ['today', '7d', '30d', 'month', 'all']

export function Earnings({ d, now, onBack, onOpenHistory }: {
  d: Dashboard
  now: number
  onBack: () => void
  onOpenHistory: () => void
}) {
  const s = d.stats
  const [range, setRange] = useState<Range>('7d')
  const [data, setData] = useState<RangeEarnings | null>(null)
  const [state, setState] = useState<'loading' | 'ready' | 'error'>('loading')
  const req = useRef(0)

  const load = useCallback(async (r: Range) => {
    const id = ++req.current
    setState('loading')
    try {
      const res = await nui('getEarnings', { range: r })
      if (id !== req.current) return
      if (res.ok && res.earnings) {
        setData(res.earnings)
        setState('ready')
      } else {
        setState('error')
      }
    } catch {
      if (id === req.current) setState('error')
    }
  }, [])

  // Reload when the range changes or a new paycheck settles.
  const settledKey = s ? `${s.allTime}:${s.paychecks}` : ''
  useEffect(() => { void load(range) }, [range, settledKey, load])

  const tiles: [string, number | undefined][] = [
    ['today', s?.today], ['yesterday', s?.yesterday],
    ['this_week', s?.thisWeek], ['last_week', s?.lastWeek],
    ['this_month', s?.thisMonth], ['all_time', s?.allTime],
  ]
  const maxJob = Math.max(1, ...(data?.byJob.map((j) => j.total) ?? [1]))
  const iconFor = (job: string) => d.jobs.find((j) => j.name === job)?.icon ?? (job === 'unemployed' ? 'wallet' : 'briefcase')

  return (
    <div className="screen screen-sub">
      <ScreenHeader title={t('earnings')} onBack={onBack} />

      <div className="tile-grid">
        {tiles.map(([key, v]) => (
          <div className="tile" key={key}>
            <span className="tile-label">{t(key)}</span>
            <span className="tile-value num">{v === undefined ? '—' : money(v)}</span>
          </div>
        ))}
      </div>

      {s && (
        <section className="card">
          <div className="card-head"><h3>{t('last_7_days')}</h3></div>
          <BarChart days={s.chart} />
        </section>
      )}

      <Chips<Range>
        value={range}
        onChange={setRange}
        options={RANGES.map((r) => ({ value: r, label: t(`range_${r}`) }))}
      />

      <section className="card">
        {state === 'error' ? (
          <ErrorState compact title={t('error_title')} text={t('db_banner')} onRetry={() => void load(range)} />
        ) : state === 'loading' && !data ? (
          <>
            <Skel w="40%" /><Skel w="60%" h="1.6rem" className="mt" />
            <Skel h="0.6rem" className="mt" />
            <Skel w="80%" className="mt" />
          </>
        ) : data ? (
          <div className={state === 'loading' ? 'is-refreshing' : ''}>
            <div className="range-total">
              <span className="tile-label">{t('total')}</span>
              <span className="big-num num">{money(data.total)}</span>
              <span className="tile-sub">{data.count === 1 ? t('paycheck_1') : t('paychecks_n', data.count)}</span>
            </div>
            <ShareBar
              parts={[
                { key: 'on', value: data.onDuty, className: 'share-green' },
                { key: 'off', value: data.offDuty, className: 'share-amber' },
                { key: 'fw', value: data.framework, className: 'share-blue' },
              ]}
            />
            <div className="legend">
              <span><i className="dot share-green" />{t('on_duty_earnings')} <b className="num">{money(data.onDuty)}</b></span>
              <span><i className="dot share-amber" />{t('off_duty_earnings')} <b className="num">{money(data.offDuty)}</b></span>
              {data.framework > 0 && (
                <span><i className="dot share-blue" />{t('city_payroll')} <b className="num">{money(data.framework)}</b></span>
              )}
            </div>
          </div>
        ) : null}
      </section>

      {data && state !== 'error' && (
        <section className="section">
          <div className="section-head"><h3>{t('by_job')}</h3></div>
          {data.byJob.length === 0 ? (
            <div className="card"><EmptyState icon="wallet" title={t('no_earnings')} /></div>
          ) : (
            <div className="card list-card">
              {data.byJob.map((j) => (
                <div className="list-row" key={j.job}>
                  <JobIcon icon={iconFor(j.job)} />
                  <div className="list-main">
                    <div className="list-line">
                      <span className="list-title">{j.job === 'unemployed' ? t('off_duty_salary') : j.label}</span>
                      <span className="list-amount num">{money(j.total)}</span>
                    </div>
                    <div className="mini-bar"><span style={{ width: `${(j.total / maxJob) * 100}%` }} /></div>
                    <span className="list-sub">{j.count === 1 ? t('paycheck_1') : t('paychecks_n', j.count)}</span>
                  </div>
                </div>
              ))}
            </div>
          )}
        </section>
      )}

      <section className="section">
        <div className="section-head">
          <h3>{t('recent_paychecks')}</h3>
          <button type="button" className="text-btn" onClick={onOpenHistory}>
            {t('view_all')} <Icon name="chevron" size="0.85rem" strokeWidth={2.2} />
          </button>
        </div>
        {!s || s.recent.length === 0 ? (
          <div className="card"><EmptyState icon="receipt" title={t('no_history')} text={t('no_history_text')} /></div>
        ) : (
          <div className="card list-card">
            {s.recent.slice(0, 5).map((r) => (
              <div className="list-row" key={r.id}>
                <span className="row-icon row-icon-green"><Icon name="wallet" size="1.05rem" /></span>
                <div className="list-main">
                  <div className="list-line">
                    <span className="list-title">{r.kind === 'off_duty' ? t('off_duty_salary') : r.label}</span>
                    <span className="list-amount num pos">+{money(r.amount)}</span>
                  </div>
                  <span className="list-sub">{r.kind === 'off_duty' ? t('bank_deposit') : kindLabel(r.kind)} · {dateTime(r.at, now)}</span>
                </div>
              </div>
            ))}
          </div>
        )}
      </section>
      {s?.timezone && <p className="footnote">{s.timezone}</p>}
    </div>
  )
}

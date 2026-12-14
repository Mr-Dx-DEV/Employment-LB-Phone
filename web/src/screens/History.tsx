import { useCallback, useEffect, useRef, useState } from 'react'
import type { HistoryItem, HistoryStatusFilter, Range } from '../types'
import { dayLabel, dayNumber, kindLabel, money, timeOfDay } from '../format'
import { Icon } from '../icons'
import { t } from '../i18n'
import { nui } from '../nui'
import { Button, Chips, EmptyState, ErrorState, ScreenHeader, Skel } from '../ui'

const STATUS: HistoryStatusFilter[] = ['all', 'settled', 'failed', 'pending']
const RANGES: Range[] = ['all', 'today', '7d', '30d', 'month']

export function History({ now, refreshKey, onBack }: { now: number; refreshKey: string; onBack: () => void }) {
  const [status, setStatus] = useState<HistoryStatusFilter>('all')
  const [range, setRange] = useState<Range>('all')
  const [items, setItems] = useState<HistoryItem[]>([])
  const [page, setPage] = useState(1)
  const [hasMore, setHasMore] = useState(false)
  const [total, setTotal] = useState(0)
  const [state, setState] = useState<'loading' | 'ready' | 'error' | 'more' | 'more-error'>('loading')
  const req = useRef(0)

  const load = useCallback(async (p: number, append: boolean) => {
    const id = ++req.current
    setState(append ? 'more' : 'loading')
    try {
      const res = await nui('getHistory', { page: p, range, status })
      if (id !== req.current) return
      if (!res.ok || !res.history) throw new Error(res.message)
      const h = res.history
      setItems((cur) => (append ? [...cur, ...h.items.filter((x) => !cur.some((c) => c.id === x.id))] : h.items))
      setPage(h.page)
      setHasMore(h.hasMore)
      setTotal(h.total)
      setState('ready')
    } catch {
      if (id === req.current) setState(append ? 'more-error' : 'error')
    }
  }, [range, status])

  useEffect(() => { void load(1, false) }, [load, refreshKey])

  // Group by day in the reporting timezone.
  const groups: { day: number; label: string; rows: HistoryItem[] }[] = []
  for (const it of items) {
    const dn = dayNumber(it.at)
    let g = groups[groups.length - 1]
    if (!g || g.day !== dn) {
      g = { day: dn, label: dayLabel(it.at, now), rows: [] }
      groups.push(g)
    }
    g.rows.push(it)
  }

  return (
    <div className="screen screen-sub">
      <ScreenHeader title={t('history')} onBack={onBack} right={state !== 'loading' && state !== 'error' ? <span className="section-meta num">{total}</span> : null} />

      <Chips<HistoryStatusFilter>
        value={status}
        onChange={setStatus}
        options={STATUS.map((s) => ({ value: s, label: t(`filter_${s}`) }))}
      />
      <Chips<Range>
        value={range}
        onChange={setRange}
        options={RANGES.map((r) => ({ value: r, label: t(`range_${r}`) }))}
      />

      {state === 'loading' ? (
        <div className="card list-card" aria-busy="true">
          {[0, 1, 2, 3, 4].map((i) => (
            <div className="list-row" key={i}>
              <Skel w="2.4rem" h="2.4rem" r="0.75rem" />
              <div className="list-main"><Skel w="55%" /><Skel w="35%" h="0.7rem" className="mt" /></div>
              <Skel w="3.5rem" />
            </div>
          ))}
        </div>
      ) : state === 'error' ? (
        <div className="card"><ErrorState compact title={t('error_title')} text={t('error_text')} onRetry={() => void load(1, false)} /></div>
      ) : items.length === 0 ? (
        <div className="card">
          <EmptyState
            icon="receipt"
            title={t('no_history')}
            text={status === 'all' && range === 'all' ? t('no_history_text') : t('no_history_filtered')}
          />
        </div>
      ) : (
        <>
          {groups.map((g) => (
            <section className="section" key={g.day}>
              <div className="group-label">{g.label}</div>
              <div className="card list-card">
                {g.rows.map((r) => <HistoryRow key={r.id} r={r} />)}
              </div>
            </section>
          ))}
          {state === 'more-error' && (
            <p className="inline-error"><Icon name="alert" size="0.9rem" /> {t('error_text')}</p>
          )}
          {(hasMore || state === 'more-error') && (
            <Button variant="secondary" block pending={state === 'more'} onClick={() => void load(page + 1, true)}>
              {state === 'more-error' ? t('retry') : t('load_more')}
            </Button>
          )}
        </>
      )}
    </div>
  )
}

function HistoryRow({ r }: { r: HistoryItem }) {
  const settled = r.status === 'settled'
  const failed = r.status === 'failed' || r.status === 'skipped'
  const tone = settled ? 'green' : failed ? 'red' : 'amber'
  const stLabel = t(`st_${r.status}`)
  const title = r.kind === 'off_duty' ? t('off_duty_salary') : r.label
  return (
    <div className={`list-row hist-row hist-${r.status}`}>
      <span className={`row-icon row-icon-${tone}`}>
        <Icon name={settled ? 'wallet' : failed ? 'close' : 'clock'} size="1.05rem" />
      </span>
      <div className="list-main">
        <div className="list-line">
          <span className="list-title">{title}</span>
          <span className={`list-amount num ${settled ? 'pos' : failed ? 'neg' : 'pend'}`}>
            {settled ? '+' : ''}{money(r.amount)}
          </span>
        </div>
        <div className="list-line list-line-sub">
          <span className="list-sub">{r.kind === 'off_duty' ? t('bank_deposit') : kindLabel(r.kind)} · {timeOfDay(r.at)}</span>
          <span className={`status-tag tag-${tone}`}>{stLabel}</span>
        </div>
      </div>
    </div>
  )
}

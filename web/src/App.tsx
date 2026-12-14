import { Component, lazy, Suspense, useCallback, useEffect, useRef, useState, type ReactNode } from 'react'
import type { ActionResponse, Dashboard, Job, NuiContract, PayResult } from './types'
import { countdown } from './charts'
import { money, setFormatContext } from './format'
import { setLocale, t } from './i18n'
import { currentTheme, loadMock, mockMode, nui, onPush, onThemeChange, onVisible } from './nui'
import { useServerClock } from './useServerClock'
import { ConfirmDialog, ErrorState, Sheet, ToastProvider, useToast, type ConfirmOptions } from './ui'
import { Home, HomeSkeleton } from './screens/Home'
import { Earnings } from './screens/Earnings'
import { History } from './screens/History'
import { JobSheetBody, PickerBody } from './screens/JobSheet'

/* Dev-only scenario switcher; compiled out of production builds. */
const DevPanel = __MOCK__ ? lazy(() => loadMock().then((m) => ({ default: m.DevPanel }))) : null

type View = 'home' | 'earnings' | 'history'
type SheetState = { type: 'job'; name: string } | { type: 'picker' } | null
type ActionEvent = 'clockIn' | 'clockOut' | 'setActive' | 'resign'

export default function App() {
  return (
    <ToastProvider>
      <Boundary>
        <Main />
      </Boundary>
    </ToastProvider>
  )
}

/** A rendering error must never leave the phone screen blank: show a retry
 *  screen and remount the app (which fetches fresh data) on retry. */
class Boundary extends Component<{ children: ReactNode }, { failed: boolean; key: number }> {
  state = { failed: false, key: 0 }

  static getDerivedStateFromError() {
    return { failed: true }
  }

  componentDidCatch(error: unknown) {
    console.error('[neon_employment] UI error', error)
  }

  render() {
    if (this.state.failed) {
      return (
        <div className="app">
          <div className="screen screen-center">
            <ErrorState
              title={t('error_title')}
              text={t('error_text')}
              onRetry={() => this.setState((s) => ({ failed: false, key: s.key + 1 }))}
            />
          </div>
        </div>
      )
    }
    return <div key={this.state.key} style={{ display: 'contents' }}>{this.props.children}</div>
  }
}

function Main() {
  const toast = useToast()
  const [d, setD] = useState<Dashboard | null>(null)
  const [status, setStatus] = useState<'loading' | 'ready' | 'error'>('loading')
  const [errorText, setErrorText] = useState<string | undefined>()
  const [stack, setStack] = useState<View[]>(['home'])
  const view = stack[stack.length - 1]
  const [sheet, setSheet] = useState<SheetState>(null)
  const [confirm, setConfirm] = useState<ConfirmOptions | null>(null)
  const [pending, setPending] = useState<string | null>(null)
  const confirmResolve = useRef<((ok: boolean) => void) | null>(null)
  const prev = useRef<Dashboard | null>(null)
  const expectRemoval = useRef<string | null>(null)
  const lastJob = useRef<Job | null>(null)
  const scroller = useRef<HTMLDivElement>(null)
  const now = useServerClock(d?.serverNow)

  /* ---------- theme ---------- */
  useEffect(() => {
    if (!document.body.getAttribute('data-theme')) document.body.setAttribute('data-theme', currentTheme())
    return onThemeChange((theme) => {
      if (document.body.getAttribute('data-theme') !== theme) document.body.setAttribute('data-theme', theme)
    })
  }, [])

  /* ---------- applying server state ---------- */
  const announce = useCallback((r: PayResult) => {
    if (r.status === 'settled') {
      toast('success', r.kind === 'on_duty' && r.job ? t('toast_paid_job', money(r.amount), r.job) : t('toast_paid', money(r.amount)))
    } else if (r.status === 'failed') {
      toast('error', t('toast_failed', money(r.amount)))
    } else if (r.status === 'unknown') {
      toast('info', t('toast_unknown', money(r.amount)))
    } else if (r.status === 'skipped') {
      toast('info', r.reason === 'afk' ? t('toast_skipped_afk') : t('toast_skipped_funds', r.job ?? ''))
    }
  }, [toast])

  const apply = useCallback((next: Dashboard) => {
    setLocale(next.locale)
    setFormatContext(next.currency, next.reporting?.utcOffsetMinutes)
    const old = prev.current
    if (old) {
      const a = old.payroll.lastResult
      const b = next.payroll.lastResult
      if (b && (!a || a.at !== b.at || a.dueAt !== b.dueAt)) announce(b)
      for (const j of old.jobs) {
        if (!next.jobs.some((n) => n.name === j.name) && expectRemoval.current !== j.name) {
          toast('info', t('job_removed', j.label))
        }
      }
    }
    prev.current = next
    setD(next)
    setStatus('ready')
  }, [announce, toast])

  const fetchDashboard = useCallback(async () => {
    try {
      const res = await nui('getDashboard', {})
      if (res.ok && res.dashboard) {
        apply(res.dashboard)
      } else if (!prev.current) {
        setErrorText(res.message)
        setStatus('error')
      }
    } catch {
      if (!prev.current) {
        setErrorText(undefined)
        setStatus('error')
      }
    }
  }, [apply])

  // Initial data is fetched on mount (not only on an onOpen push), then kept
  // live by server pushes. Re-fetched when the phone shows the app again.
  useEffect(() => {
    void fetchDashboard()
    const offDash = onPush('dashboard', (data) => { if (data) apply(data) })
    const offReload = onPush('reload', () => void fetchDashboard())
    const offVis = onVisible(() => void fetchDashboard())
    return () => { offDash(); offReload(); offVis() }
  }, [fetchDashboard, apply])

  /* ---------- countdown reached zero: wait for the server's outcome ---------- */
  const cdState = d ? countdown(d.payroll, now).state : 'inactive'
  const dueKey = d?.payroll.nextPayAt ?? 0
  useEffect(() => {
    if (cdState !== 'processing') return
    // Pushes normally arrive first; these bounded re-fetches are a fallback.
    const timers = [3000, 8000, 20000].map((ms) => window.setTimeout(() => void fetchDashboard(), ms))
    const slow = window.setInterval(() => void fetchDashboard(), 30000)
    return () => { timers.forEach(window.clearTimeout); window.clearInterval(slow) }
  }, [cdState, dueKey, fetchDashboard])

  /* ---------- mock preview deep links (?view=, ?sheet=); compiled out of production ---------- */
  const deepLinked = useRef(false)
  useEffect(() => {
    if (!__MOCK__ || !mockMode || deepLinked.current || !d) return
    deepLinked.current = true
    const q = new URLSearchParams(window.location.search)
    const v = q.get('view')
    if (v === 'earnings' || v === 'history') setStack(v === 'history' ? ['home', 'earnings', 'history'] : ['home', 'earnings'])
    const sh = q.get('sheet')
    if (sh === 'picker') setSheet({ type: 'picker' })
    else if (sh) setSheet({ type: 'job', name: sh })
  }, [d])

  /* ---------- job removed while its sheet is open ---------- */
  useEffect(() => {
    if (sheet?.type === 'job' && d && !d.jobs.some((j) => j.name === sheet.name)) setSheet(null)
    if (sheet?.type === 'picker' && d && d.jobs.length === 0) setSheet(null)
  }, [d, sheet])

  /* ---------- navigation ---------- */
  const push = useCallback((v: View) => {
    setStack((s) => (s[s.length - 1] === v ? s : [...s, v]))
    scroller.current?.scrollTo({ top: 0 })
  }, [])
  const back = useCallback(() => {
    setStack((s) => (s.length > 1 ? s.slice(0, -1) : s))
    scroller.current?.scrollTo({ top: 0 })
  }, [])

  /* ---------- confirmations ---------- */
  const ask = useCallback((options: ConfirmOptions) => new Promise<boolean>((resolve) => {
    confirmResolve.current = resolve
    setConfirm(options)
  }), [])
  const onConfirm = (ok: boolean) => {
    setConfirm(null)
    confirmResolve.current?.(ok)
    confirmResolve.current = null
  }

  /* ---------- actions (all validated again on the server) ---------- */
  const run = useCallback(async <E extends ActionEvent>(key: string, event: E, data: NuiContract[E]['req']): Promise<boolean> => {
    setPending(key)
    try {
      const res = (await nui(event, data)) as ActionResponse
      if (res.dashboard) apply(res.dashboard)
      if (res.message) toast(res.ok ? 'success' : 'error', res.message)
      else if (!res.ok) toast('error', t('action_failed'))
      return res.ok
    } catch {
      toast('error', t('action_failed'))
      void fetchDashboard()
      return false
    } finally {
      setPending(null)
    }
  }, [apply, toast, fetchDashboard])

  const clockIn = useCallback(async (job: Job) => {
    if (!d || pending) return
    if (sheet?.type === 'picker') setSheet(null)
    const active = d.active
    if (active && active.name !== job.name) {
      const ok = await ask({
        title: t('switch_title'),
        body: d.onDuty ? t('switch_body', active.label, job.label) : t('switch_body_off', active.label, job.label),
        confirm: d.onDuty ? t('switch_confirm') : t('clock_in'),
        variant: 'green',
      })
      if (!ok) return
    }
    await run(`clockIn:${job.name}`, 'clockIn', { job: job.name })
  }, [d, pending, sheet, ask, run])

  const clockOut = useCallback(() => { void run('clockOut', 'clockOut', {}) }, [run])

  const setActive = useCallback(async (job: Job) => {
    if (!d || pending) return
    if (d.active && d.active.name !== job.name) {
      const ok = await ask({
        title: t('switch_title'),
        body: d.onDuty ? t('switch_body_active', d.active.label, job.label) : t('switch_body_off', d.active.label, job.label),
        confirm: t('set_active'),
        variant: 'primary',
      })
      if (!ok) return
    }
    await run(`setActive:${job.name}`, 'setActive', { job: job.name })
  }, [d, pending, ask, run])

  const resign = useCallback(async (job: Job) => {
    if (pending) return
    const ok = await ask({ title: t('resign_title', job.label), body: t('resign_body'), confirm: t('resign_confirm'), variant: 'danger' })
    if (!ok) return
    expectRemoval.current = job.name
    const done = await run(`resign:${job.name}`, 'resign', { job: job.name })
    if (done) setSheet(null)
    window.setTimeout(() => { expectRemoval.current = null }, 2000)
  }, [pending, ask, run])

  /* ---------- render ---------- */
  const sheetJob = sheet?.type === 'job' ? d?.jobs.find((j) => j.name === sheet.name) ?? null : null
  if (sheetJob) lastJob.current = sheetJob
  const shownJob = sheetJob ?? lastJob.current

  let body
  if (!d && status === 'error') {
    body = (
      <div className="screen screen-center">
        <ErrorState title={t('error_title')} text={errorText ?? t('error_text')} onRetry={() => { setStatus('loading'); void fetchDashboard() }} />
      </div>
    )
  } else if (!d) {
    body = <HomeSkeleton />
  } else if (view === 'earnings') {
    body = <Earnings key="earnings" d={d} now={now} onBack={back} onOpenHistory={() => push('history')} />
  } else if (view === 'history') {
    body = (
      <History
        key="history"
        now={now}
        refreshKey={`${d.stats?.paychecks ?? 0}:${d.payroll.lastResult?.at ?? 0}`}
        onBack={back}
      />
    )
  } else {
    body = (
      <Home
        d={d}
        now={now}
        a={{
          pending,
          clockIn: (j) => void clockIn(j),
          clockInPicker: () => setSheet({ type: 'picker' }),
          clockOut,
          openJob: (j) => setSheet({ type: 'job', name: j.name }),
          openEarnings: () => push('earnings'),
          openHistory: () => push('history'),
        }}
      />
    )
  }

  return (
    <div className="app">
      <div className="scroller" ref={scroller}>
        <div className={`view view-${view}`} key={d ? view : 'boot'}>{body}</div>
      </div>

      <Sheet open={sheet?.type === 'job' && !!sheetJob} onClose={() => setSheet(null)} label={shownJob?.label ?? ''}>
        {d && shownJob && (
          <JobSheetBody
            job={shownJob}
            d={d}
            now={now}
            pending={pending}
            onClockIn={(j) => void clockIn(j)}
            onClockOut={clockOut}
            onSetActive={(j) => void setActive(j)}
            onResign={(j) => void resign(j)}
          />
        )}
      </Sheet>

      <Sheet open={sheet?.type === 'picker'} onClose={() => setSheet(null)} label={t('choose_job')}>
        {d && <PickerBody d={d} pending={pending} onPick={(j) => void clockIn(j)} />}
      </Sheet>

      <ConfirmDialog options={confirm} onResult={onConfirm} />

      {__MOCK__ && mockMode && DevPanel && (
        <Suspense fallback={null}>
          <DevPanel onChange={() => { prev.current = null; setD(null); setStatus('loading'); setStack(['home']); setSheet(null); void fetchDashboard() }} />
        </Suspense>
      )}
    </div>
  )
}

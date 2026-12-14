import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from 'react'
import { Icon } from './icons'
import { t } from './i18n'

/* ---------------- Toasts ---------------- */

export type ToastKind = 'success' | 'error' | 'info'
interface Toast { id: number; kind: ToastKind; text: string; leaving?: boolean }

const ToastCtx = createContext<(kind: ToastKind, text: string) => void>(() => {})
export const useToast = () => useContext(ToastCtx)

export function ToastProvider({ children }: { children: ReactNode }) {
  const [toasts, setToasts] = useState<Toast[]>([])
  const seq = useRef(0)

  const push = useCallback((kind: ToastKind, text: string) => {
    if (!text) return
    const id = ++seq.current
    setToasts((list) => [...list.filter((x) => x.text !== text).slice(-2), { id, kind, text }])
    window.setTimeout(() => setToasts((list) => list.map((x) => (x.id === id ? { ...x, leaving: true } : x))), 3200)
    window.setTimeout(() => setToasts((list) => list.filter((x) => x.id !== id)), 3500)
  }, [])

  return (
    <ToastCtx.Provider value={push}>
      {children}
      <div className="toasts" role="status" aria-live="polite">
        {toasts.map((x) => (
          <div key={x.id} className={`toast toast-${x.kind}${x.leaving ? ' leaving' : ''}`}>
            <span className="toast-icon">
              <Icon name={x.kind === 'success' ? 'check' : x.kind === 'error' ? 'alert' : 'info'} size="0.95rem" strokeWidth={2.2} />
            </span>
            <span>{x.text}</span>
          </div>
        ))}
      </div>
    </ToastCtx.Provider>
  )
}

/* ---------------- Buttons ---------------- */

type BtnVariant = 'primary' | 'amber' | 'green' | 'secondary' | 'danger' | 'ghost'

export function Button(props: {
  variant?: BtnVariant
  size?: 'sm' | 'md' | 'lg'
  pending?: boolean
  disabled?: boolean
  block?: boolean
  icon?: string
  onClick?: () => void
  children: ReactNode
}) {
  const { variant = 'secondary', size = 'md', pending, disabled, block, icon, onClick, children } = props
  return (
    <button
      type="button"
      className={`btn btn-${variant} btn-${size}${block ? ' btn-block' : ''}${pending ? ' is-pending' : ''}`}
      disabled={disabled || pending}
      aria-busy={pending || undefined}
      onClick={(e) => {
        e.stopPropagation()
        onClick?.()
      }}
    >
      {pending ? <Spinner /> : icon ? <Icon name={icon} size="1.05em" strokeWidth={2} /> : null}
      <span>{children}</span>
    </button>
  )
}

export function Spinner({ size = '1em' }: { size?: string }) {
  return (
    <svg className="spinner" width={size} height={size} viewBox="0 0 24 24" aria-hidden="true">
      <circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" strokeWidth="3" opacity="0.25" />
      <path d="M21 12a9 9 0 0 0-9-9" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round" />
    </svg>
  )
}

/* ---------------- Chips (segmented filters) ---------------- */

export function Chips<T extends string>({ value, options, onChange }: {
  value: T
  options: { value: T; label: string }[]
  onChange: (v: T) => void
}) {
  return (
    <div className="chips" role="tablist">
      {options.map((o) => (
        <button
          key={o.value}
          type="button"
          role="tab"
          aria-selected={o.value === value}
          className={`chip${o.value === value ? ' is-on' : ''}`}
          onClick={() => onChange(o.value)}
        >
          {o.label}
        </button>
      ))}
    </div>
  )
}

/* ---------------- Skeleton ---------------- */

export function Skel({ w = '100%', h = '0.9rem', r = '0.4rem', className = '' }: { w?: string; h?: string; r?: string; className?: string }) {
  return <span className={`skel ${className}`} style={{ width: w, height: h, borderRadius: r }} />
}

/* ---------------- Sheet (bottom drawer inside the phone) ---------------- */

export function Sheet({ open, onClose, children, label }: { open: boolean; onClose: () => void; children: ReactNode; label: string }) {
  const [mounted, setMounted] = useState(open)
  const [shown, setShown] = useState(false)

  useEffect(() => {
    if (open) {
      setMounted(true)
      // Let the closed state paint once so the slide-in transition runs.
      const id = window.setTimeout(() => setShown(true), 20)
      return () => window.clearTimeout(id)
    }
    setShown(false)
    const id = window.setTimeout(() => setMounted(false), 260)
    return () => window.clearTimeout(id)
  }, [open])

  if (!mounted) return null
  return (
    <div className={`sheet-layer${shown ? ' is-open' : ''}`}>
      <div className="sheet-backdrop" onClick={onClose} />
      <div className="sheet" role="dialog" aria-modal="true" aria-label={label}>
        <div className="sheet-grabber" />
        {children}
      </div>
    </div>
  )
}

/* ---------------- Confirm dialog ---------------- */

export interface ConfirmOptions {
  title: string
  body: string
  confirm: string
  variant?: BtnVariant
}

export function ConfirmDialog({ options, onResult }: { options: ConfirmOptions | null; onResult: (ok: boolean) => void }) {
  const [shown, setShown] = useState(false)
  useEffect(() => {
    if (!options) { setShown(false); return }
    const id = window.setTimeout(() => setShown(true), 20)
    return () => window.clearTimeout(id)
  }, [options])
  if (!options) return null
  return (
    <div className={`dialog-layer${shown ? ' is-open' : ''}`}>
      <div className="dialog-backdrop" onClick={() => onResult(false)} />
      <div className="dialog" role="alertdialog" aria-modal="true" aria-label={options.title}>
        <h3>{options.title}</h3>
        <p>{options.body}</p>
        <div className="dialog-actions">
          <Button variant="secondary" block onClick={() => onResult(false)}>{t('cancel')}</Button>
          <Button variant={options.variant ?? 'primary'} block onClick={() => onResult(true)}>{options.confirm}</Button>
        </div>
      </div>
    </div>
  )
}

/* ---------------- Screen header (sub screens) ---------------- */

export function ScreenHeader({ title, onBack, right }: { title: string; onBack: () => void; right?: ReactNode }) {
  return (
    <div className="screen-header">
      <button type="button" className="back-btn" onClick={onBack} aria-label={t('back')}>
        <Icon name="back" size="1.2rem" strokeWidth={2.2} />
        <span>{t('back')}</span>
      </button>
      <h2>{title}</h2>
      <div className="screen-header-right">{right}</div>
    </div>
  )
}

/* ---------------- Inline states ---------------- */

export function ErrorState({ title, text, onRetry, compact }: { title: string; text?: string; onRetry?: () => void; compact?: boolean }) {
  return (
    <div className={`state${compact ? ' state-compact' : ''}`}>
      <div className="state-icon state-icon-error"><Icon name="alert" size="1.4rem" /></div>
      <h3>{title}</h3>
      {text && <p>{text}</p>}
      {onRetry && <Button variant="secondary" icon="refresh" onClick={onRetry}>{t('retry')}</Button>}
    </div>
  )
}

export function EmptyState({ icon, title, text }: { icon: string; title: string; text?: string }) {
  return (
    <div className="state state-compact">
      <div className="state-icon"><Icon name={icon} size="1.4rem" /></div>
      <h3>{title}</h3>
      {text && <p>{text}</p>}
    </div>
  )
}

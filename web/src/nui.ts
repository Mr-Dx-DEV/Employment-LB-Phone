import type { NuiContract, NuiEvent, PushContract } from './types'

/* Globals injected by LB Phone into custom app iframes (lb-phone 2.8.x):
   resourceName, appName, appIdentifier, settings, components, fetchNui,
   useNuiEvent, OnSettingsChange. */
type PhoneGlobals = {
  resourceName?: string
  settings?: { display?: { theme?: string } }
  fetchNui?: (event: string, data?: unknown, scriptName?: string) => Promise<unknown>
}

const g = globalThis as unknown as PhoneGlobals & Window

/**
 * Mock mode exists only in bundles built with `npm run dev` or
 * `npm run build:mock` (__MOCK__ = true). `npm run build` compiles __MOCK__ to
 * false, so the mock module is removed from the production bundle entirely.
 * As a second guard it also refuses to run on a FiveM NUI origin.
 */
const onFiveM = /^cfx-nui-/.test(window.location.hostname) || window.location.protocol === 'nui:'
export const mockMode: boolean = __MOCK__ && !onFiveM

type MockModule = typeof import('./mock/mock')
let mockModule: Promise<MockModule> | null = null
export function loadMock(): Promise<MockModule> {
  if (__MOCK__ && mockMode) {
    mockModule ??= import('./mock/mock')
    return mockModule
  }
  return Promise.reject(new Error('mock disabled'))
}

const TIMEOUT_MS = 15000

function withTimeout<T>(p: Promise<T>, event: string): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const id = window.setTimeout(() => reject(new Error(`${event} timed out`)), TIMEOUT_MS)
    p.then(
      (v) => { window.clearTimeout(id); resolve(v) },
      (e) => { window.clearTimeout(id); reject(e) },
    )
  })
}

/** Typed NUI request through LB Phone's fetchNui (falls back to a plain POST). */
export async function nui<E extends NuiEvent>(event: E, data: NuiContract[E]['req']): Promise<NuiContract[E]['res']> {
  if (__MOCK__ && mockMode) {
    const m = await loadMock()
    return m.mockNui(event, data)
  }
  if (typeof g.fetchNui === 'function') {
    const res = await withTimeout(g.fetchNui(event, data), event)
    if (res === undefined || res === null) throw new Error(`no response for ${event}`)
    return res as NuiContract[E]['res']
  }
  const resource = g.resourceName ?? 'neon_employment'
  const res = await withTimeout(
    fetch(`https://${resource}/${event}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=UTF-8' },
      body: JSON.stringify(data),
    }),
    event,
  )
  if (!res.ok) throw new Error(`${res.status} ${res.statusText}`)
  return (await res.json()) as NuiContract[E]['res']
}

/** Subscribe to messages sent with SendCustomAppMessage({ action, data }). */
export function onPush<A extends keyof PushContract>(action: A, handler: (data: PushContract[A]) => void): () => void {
  const listener = (event: MessageEvent) => {
    const msg = event.data as { action?: string; data?: PushContract[A] } | null
    if (msg && typeof msg === 'object' && msg.action === action) handler(msg.data as PushContract[A])
  }
  window.addEventListener('message', listener)
  return () => window.removeEventListener('message', listener)
}

export type Theme = 'dark' | 'light'

export function currentTheme(): Theme {
  const fromBody = document.body.getAttribute('data-theme')
  if (fromBody === 'light' || fromBody === 'dark') return fromBody
  const fromSettings = g.settings?.display?.theme
  if (fromSettings === 'light' || fromSettings === 'dark') return fromSettings
  return 'dark'
}

export function onThemeChange(cb: (theme: Theme) => void): () => void {
  // LB Phone posts { type: 'settingsUpdated', settings } and flips data-theme on <body>.
  const listener = (event: MessageEvent) => {
    const msg = event.data as { type?: string; settings?: { display?: { theme?: string } } } | null
    if (msg && typeof msg === 'object' && msg.type === 'settingsUpdated') {
      const t = msg.settings?.display?.theme
      if (t === 'light' || t === 'dark') cb(t)
    }
  }
  window.addEventListener('message', listener)
  const observer = new MutationObserver(() => cb(currentTheme()))
  observer.observe(document.body, { attributes: true, attributeFilter: ['data-theme'] })
  return () => {
    window.removeEventListener('message', listener)
    observer.disconnect()
  }
}

/** Called when the app becomes visible again (LB Phone keeps the iframe). */
export function onVisible(cb: () => void): () => void {
  const listener = () => { if (document.visibilityState === 'visible') cb() }
  document.addEventListener('visibilitychange', listener)
  return () => document.removeEventListener('visibilitychange', listener)
}

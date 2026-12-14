import { createRoot } from 'react-dom/client'
import App from './App'
import { mockMode } from './nui'
import './fonts.css'
import './styles.css'

const container = document.getElementById('root')!
const root = createRoot(container)
let rendered = false

const render = () => {
  if (rendered) return
  rendered = true
  document.body.classList.add('app')
  root.render(<App />)
}

/** LB Phone has injected its globals into this iframe. */
const inPhone = () => typeof (globalThis as { fetchNui?: unknown }).fetchNui === 'function'

if (__MOCK__ && mockMode) {
  // Browser preview: ?frame=0 hides the phone frame, ?theme=light|dark,
  // ?scenario=<name> (see src/mock/mock.tsx).
  const params = new URLSearchParams(window.location.search)
  if (params.get('frame') !== '0') document.body.classList.add('dev')
  document.body.setAttribute('data-theme', params.get('theme') === 'light' ? 'light' : 'dark')
  render()
} else {
  // LB Phone injects its globals (fetchNui, settings, ...) and then posts
  // 'componentsLoaded'. Render after that so fetchNui exists. The app then
  // fetches its own data on mount.
  window.addEventListener('message', (event) => {
    if (event.data === 'componentsLoaded') render()
  })
  // The page is only ever loaded inside LB Phone (the resource has no
  // ui_page), so it is always safe to render. Safety nets if the message
  // was missed: render as soon as fetchNui exists, and at the latest after
  // 1.5 s (nui() then falls back to a direct NUI POST to this resource).
  const poll = window.setInterval(() => {
    if (inPhone()) {
      window.clearInterval(poll)
      render()
    }
  }, 100)
  window.setTimeout(() => {
    window.clearInterval(poll)
    render()
  }, 1500)
}

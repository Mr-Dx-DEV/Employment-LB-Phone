// Renders public/icon.svg to public/icon.png (512x512) and
// public/icon-256.png (256x256) with a locally installed headless Chrome/Edge.
// Usage: npm run icons   (re-run after editing icon.svg, then npm run build)
import { execFileSync } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const svg = readFileSync(join(root, 'public', 'icon.svg'), 'utf8')

const candidates = [
  process.env.CHROME_PATH,
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  'C:/Program Files/Microsoft/Edge/Application/msedge.exe',
  '/usr/bin/google-chrome',
  '/usr/bin/chromium',
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
].filter(Boolean)
const browser = candidates.find((p) => existsSync(p))
if (!browser) {
  console.error('No Chrome/Edge found. Set CHROME_PATH.')
  process.exit(1)
}

const work = mkdtempSync(join(tmpdir(), 'neon-icon-'))
try {
  for (const [size, out] of [[512, 'icon.png'], [256, 'icon-256.png']]) {
    const html = join(work, `icon-${size}.html`)
    writeFileSync(html, `<!doctype html><html><head><style>html,body{margin:0;background:transparent}svg{display:block;width:${size}px;height:${size}px}</style></head><body>${svg}</body></html>`)
    const target = join(root, 'public', out)
    execFileSync(browser, [
      '--headless=new', '--disable-gpu', '--hide-scrollbars', '--force-device-scale-factor=1',
      `--user-data-dir=${join(work, 'profile')}`,
      '--default-background-color=00000000',
      `--window-size=${size},${size}`,
      `--screenshot=${target}`,
      pathToFileURL(html).href,
    ], { stdio: 'ignore' })
    if (!existsSync(target)) throw new Error(`failed to render ${out}`)
    console.log(`wrote public/${out}`)
  }
} finally {
  rmSync(work, { recursive: true, force: true })
}

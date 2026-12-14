/* Original line icons (24x24, stroke based). No icon library. */
import type { ReactElement } from 'react'

const paths: Record<string, ReactElement> = {
  briefcase: (
    <>
      <rect x="3" y="7" width="18" height="13" rx="2.5" />
      <path d="M9 7V5.5A1.5 1.5 0 0 1 10.5 4h3A1.5 1.5 0 0 1 15 5.5V7" />
      <path d="M3 12.5h18" />
      <path d="M11 12.5v1.5h2v-1.5" />
    </>
  ),
  police: (
    <>
      <path d="M12 3l7 3v5.5c0 4.4-3 8.1-7 9.5-4-1.4-7-5.1-7-9.5V6z" />
      <path d="M9.2 12l2 2 3.6-3.8" />
    </>
  ),
  medical: (
    <>
      <path d="M9.5 3.5h5v6h6v5h-6v6h-5v-6h-6v-5h6z" />
    </>
  ),
  heart: <path d="M12 20s-7.5-4.6-7.5-10.2A4.3 4.3 0 0 1 12 7.2a4.3 4.3 0 0 1 7.5 2.6C19.5 15.4 12 20 12 20z" />,
  mechanic: (
    <path d="M14.5 5.5a4 4 0 0 0-5.2 5.2L4 16l4 4 5.3-5.3a4 4 0 0 0 5.2-5.2l-2.4 2.4-2.6-.4-.4-2.6z" />
  ),
  taxi: (
    <>
      <path d="M5 16V12l1.8-4.2A2 2 0 0 1 8.6 6.5h6.8a2 2 0 0 1 1.8 1.3L19 12v4" />
      <rect x="3.5" y="12" width="17" height="5" rx="1.5" />
      <circle cx="7.5" cy="18.5" r="1.5" />
      <circle cx="16.5" cy="18.5" r="1.5" />
    </>
  ),
  restaurant: (
    <>
      <path d="M7 3.5v17" />
      <path d="M4.5 3.5v4.5a2.5 2.5 0 0 0 5 0V3.5" />
      <path d="M17 20.5V3.5c-2.2 1-3.5 3.4-3.5 6.5v3.5H17" />
    </>
  ),
  truck: (
    <>
      <path d="M3 6.5h11v9.5H3z" />
      <path d="M14 9.5h3.8l3.2 3.5v3H14z" />
      <circle cx="7" cy="17.5" r="1.8" />
      <circle cx="17.5" cy="17.5" r="1.8" />
    </>
  ),
  shop: (
    <>
      <path d="M4 9l1.5-4.5h13L20 9" />
      <path d="M4 9a2.7 2.7 0 0 0 5.3 0 2.7 2.7 0 0 0 5.4 0A2.7 2.7 0 0 0 20 9" />
      <path d="M5.5 11.5V20h13v-8.5" />
      <path d="M10 20v-4.5h4V20" />
    </>
  ),
  legal: (
    <>
      <path d="M12 4v16M7 20h10M5 7h14" />
      <path d="M7 7l-3 6a3 3 0 0 0 6 0zM17 7l-3 6a3 3 0 0 0 6 0z" />
    </>
  ),
  media: (
    <>
      <rect x="3" y="6.5" width="18" height="13" rx="2.5" />
      <circle cx="12" cy="13" r="3.5" />
      <path d="M8.5 6.5l1.2-2h4.6l1.2 2" />
    </>
  ),
  farm: (
    <>
      <path d="M12 20V10" />
      <path d="M12 13c-4 0-6-2.5-6-6 4 0 6 2.5 6 6zM12 11c0-3.5 2-6 6-6 0 3.5-2 6-6 6z" />
    </>
  ),
  security: (
    <>
      <rect x="5" y="10.5" width="14" height="10" rx="2.5" />
      <path d="M8 10.5V8a4 4 0 0 1 8 0v2.5" />
      <path d="M12 14.5v2.5" />
    </>
  ),
  government: (
    <>
      <path d="M3.5 9.5L12 4l8.5 5.5z" />
      <path d="M5.5 10v7.5M9.5 10v7.5M14.5 10v7.5M18.5 10v7.5M3.5 20h17" />
    </>
  ),
  clock: (
    <>
      <circle cx="12" cy="12" r="8.5" />
      <path d="M12 7.5V12l3 2" />
    </>
  ),
  wallet: (
    <>
      <rect x="3" y="6" width="18" height="13" rx="2.5" />
      <path d="M16 12.5h2.5" />
      <path d="M3 9.5h18" />
    </>
  ),
  receipt: (
    <>
      <path d="M6 3.5h12v17l-2.5-1.5-2 1.5-1.5-1.5-1.5 1.5-2-1.5L6 20.5z" />
      <path d="M9 8h6M9 11.5h6M9 15h3.5" />
    </>
  ),
  refresh: (
    <>
      <path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3" />
      <path d="M19.5 4.5v4h-4" />
    </>
  ),
  chevron: <path d="M9 6l6 6-6 6" />,
  back: <path d="M15 6l-6 6 6 6" />,
  login: (
    <>
      <path d="M14 4h4a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-4" />
      <path d="M10 16l4-4-4-4M14 12H4" />
    </>
  ),
  logout: (
    <>
      <path d="M10 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h4" />
      <path d="M15 16l4-4-4-4M19 12H9" />
    </>
  ),
  check: <path d="M5 12.5l4.5 4.5L19 7.5" />,
  close: <path d="M6 6l12 12M18 6L6 18" />,
  info: (
    <>
      <circle cx="12" cy="12" r="8.5" />
      <path d="M12 11v5M12 8h.01" />
    </>
  ),
  alert: (
    <>
      <path d="M12 4l9 15.5H3z" />
      <path d="M12 10v4M12 17h.01" />
    </>
  ),
  database: (
    <>
      <ellipse cx="12" cy="6" rx="7" ry="2.5" />
      <path d="M5 6v12c0 1.4 3.1 2.5 7 2.5s7-1.1 7-2.5V6" />
      <path d="M5 12c0 1.4 3.1 2.5 7 2.5s7-1.1 7-2.5" />
    </>
  ),
  door: (
    <>
      <path d="M6 20.5V4.5a1 1 0 0 1 1-1h10a1 1 0 0 1 1 1v16" />
      <path d="M4 20.5h16M14.5 12h.01" />
    </>
  ),
}

/* Legacy / alias keys accepted from config/config.lua */
const aliases: Record<string, string> = { food: 'restaurant', ems: 'medical', construction: 'mechanic' }

export function Icon({ name, size = '1.25rem', className, strokeWidth = 1.8 }: { name: string; size?: string; className?: string; strokeWidth?: number }) {
  const key = aliases[name] ?? name
  return (
    <svg
      className={className}
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={strokeWidth}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {paths[key] ?? paths.briefcase}
    </svg>
  )
}

const tints: Record<string, string> = {
  police: '#6EA8FE', medical: '#F07A7A', heart: '#F07A7A', mechanic: '#F3BC5C', taxi: '#F5D565',
  restaurant: '#F59E66', truck: '#B39DFA', shop: '#5ED3C3', legal: '#B9A6F7', media: '#F08CC0',
  farm: '#7DD87F', security: '#A1A1AA', government: '#7CC4F2', briefcase: '#60D89D',
}

/** Job icon tile. `icon` may be a built-in key or an image URL. */
export function JobIcon({ icon, size = 'md' }: { icon: string; size?: 'md' | 'lg' }) {
  const isUrl = /^(https?:|nui:)/.test(icon)
  const key = aliases[icon] ?? icon
  const tint = tints[key] ?? tints.briefcase
  return (
    <div className={`job-icon job-icon-${size}`} style={{ ['--tint' as string]: tint, ['--tint-bg' as string]: `${tint}1f` }}>
      {isUrl ? <img src={icon} alt="" /> : <Icon name={key} size={size === 'lg' ? '1.6rem' : '1.3rem'} />}
    </div>
  )
}

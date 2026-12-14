import { useEffect, useRef, useState } from 'react'

/**
 * Local clock synchronised to the server's unix time. The offset is measured
 * whenever a payload with `serverNow` arrives, so countdowns stay correct even
 * if the player's PC clock is wrong. Ticks are purely local: no NUI or
 * network traffic per second. The interval only runs while the page is
 * visible.
 */
export function useServerClock(serverNow: number | undefined) {
  const offset = useRef(0)
  const [now, setNow] = useState(() => Math.floor(Date.now() / 1000))

  useEffect(() => {
    if (typeof serverNow === 'number') offset.current = serverNow - Date.now() / 1000
    setNow(Math.floor(Date.now() / 1000 + offset.current))
  }, [serverNow])

  useEffect(() => {
    let id = 0
    const tick = () => setNow(Math.floor(Date.now() / 1000 + offset.current))
    const start = () => {
      if (id) return
      tick()
      id = window.setInterval(tick, 1000)
    }
    const stop = () => {
      window.clearInterval(id)
      id = 0
    }
    const onVis = () => (document.visibilityState === 'visible' ? start() : stop())
    start()
    document.addEventListener('visibilitychange', onVis)
    return () => {
      stop()
      document.removeEventListener('visibilitychange', onVis)
    }
  }, [])

  return now
}

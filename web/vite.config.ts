import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// The phone loads the app from https://cfx-nui-<resource>/web/dist/index.html,
// so every asset path must be relative.
//
// __MOCK__ is a compile-time constant:
//   npm run dev        -> true  (browser preview with mock data)
//   npm run build:mock -> true  (static mock preview, NOT shipped)
//   npm run build      -> false (production; the mock code is removed by
//                                 dead-code elimination and never shipped)
export default defineConfig(({ command, mode }) => {
  const mock = command === 'serve' || mode === 'mock'
  return {
    base: './',
    plugins: [react()],
    define: {
      __MOCK__: JSON.stringify(mock),
    },
    build: {
      outDir: mock ? '.mock-dist' : 'dist',
      emptyOutDir: true,
      assetsDir: 'assets',
      target: 'es2020',
      sourcemap: false,
      assetsInlineLimit: 0,
    },
    server: {
      port: 5180,
    },
  }
})

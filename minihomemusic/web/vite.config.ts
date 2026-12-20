import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

const apiTarget = process.env.MINIHOMEMUSIC_API || process.env.MIMUSIC_API || 'http://127.0.0.1:8090'

export default defineConfig({
  plugins: [react()],
  server: {
    host: '0.0.0.0',
    port: 5173,
    proxy: {
      '/api': {
        target: apiTarget,
        changeOrigin: true,
      },
    },
  },
  build: {
    outDir: 'dist',
    emptyOutDir: true,
  },
})

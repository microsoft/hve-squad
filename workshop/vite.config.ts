import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

// https://vite.dev/config/
export default defineConfig({
  base: './',
  build: {
    outDir: '../_site/workshop',
    emptyOutDir: true,
  },
  plugins: [react()],
})

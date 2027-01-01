import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import path from 'path'

// Builds the landing page's one React component into site/deploy/epoche-finale.js.
// Separate from the root config, which inlines everything into bundle.html.
// Run by site/assemble.zsh after site/public has been copied into place.
export default defineConfig({
  root: import.meta.dirname,
  publicDir: false,
  plugins: [react()],
  define: { 'process.env.NODE_ENV': JSON.stringify('production') },
  build: {
    outDir: path.resolve(import.meta.dirname, 'deploy'),
    emptyOutDir: false,
    lib: {
      entry: path.resolve(import.meta.dirname, 'src/epoche-finale.tsx'),
      formats: ['es'],
      fileName: () => 'epoche-finale.js',
    },
  },
})

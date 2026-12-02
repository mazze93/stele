import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

// ADR 0004 amendment (2026-12-02): while the hosted app holds a pasted key, its
// CSP limits where the page can send data. These checks fail the build if the
// policy is dropped, weakened to report-only, or drifts from the stele-core
// origin the bundle is built against.
const root = resolve(__dirname, '../../..')
const headers = readFileSync(resolve(root, 'site/public/_headers'), 'utf8')
const assemble = readFileSync(resolve(root, 'site/assemble.zsh'), 'utf8')

function appBlock(): string {
  const start = headers.indexOf('\n/app/*\n')
  expect(start, 'an /app/* block exists in site/public/_headers').toBeGreaterThan(-1)
  const rest = headers.slice(start + '\n/app/*\n'.length)
  const end = rest.search(/\n\S/)
  return end === -1 ? rest : rest.slice(0, end)
}

function directive(block: string, name: string): string[] {
  const policy = block.match(/^\s+Content-Security-Policy:\s*(.+)$/m)?.[1] ?? ''
  const found = policy.split(';').map(d => d.trim()).find(d => d.startsWith(`${name} `))
  return found ? found.split(/\s+/).slice(1) : []
}

describe('hosted app CSP (BYOK stopgap)', () => {
  it('is enforced, not report-only', () => {
    const block = appBlock()
    expect(block).toMatch(/^\s+Content-Security-Policy:/m)
    expect(block).not.toMatch(/Report-Only/)
  })

  it('lets the page connect only to itself, the model API, stele-core and the beacon', () => {
    const coreUrl = assemble.match(/VITE_STELE_CORE_URL=(\S+)/)?.[1]
    expect(coreUrl, 'site/assemble.zsh sets VITE_STELE_CORE_URL').toBeTruthy()
    expect(new Set(directive(appBlock(), 'connect-src'))).toEqual(new Set([
      "'self'", 'https://api.anthropic.com', new URL(coreUrl!).origin, 'https://cloudflareinsights.com',
    ]))
  })

  it('closes the other common exfiltration sinks', () => {
    const block = appBlock()
    expect(directive(block, 'img-src')).not.toContain('*')
    expect(directive(block, 'form-action')).toEqual(["'none'"])
    expect(directive(block, 'object-src')).toEqual(["'none'"])
    expect(directive(block, 'base-uri')).toEqual(["'none'"])
    expect(directive(block, 'frame-src')).toEqual(["'none'"])
  })
})

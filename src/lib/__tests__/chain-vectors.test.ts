import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { chainInput, type AuditAction, type AuditExtras } from '@/lib/audit'

// The browser chain and the stele-core chain never exchange hashes, but they
// share one v2 encoding. The same vectors are checked against the server
// encoder in stele-core/test/chain-vectors.test.ts; this half holds the
// browser to them. Expected values come from an independent encoder.
type Vector = {
  name: string
  prevHash: string
  sessionId: string
  timestamp: string
  event: { action: AuditAction } & AuditExtras
  preimage: string
  sha256: string
}

const root = resolve(__dirname, '../../..')
const file = JSON.parse(readFileSync(resolve(root, 'test-vectors/chain-v2.json'), 'utf8')) as {
  chainVersion: string
  vectors: Vector[]
}

async function sha256(input: string): Promise<string> {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input))
  return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, '0')).join('')
}

describe('browser chain encoder matches the shared v2 vectors', () => {
  it('fixture is the v2 encoding and is non-empty', () => {
    expect(file.chainVersion).toBe('v2')
    expect(file.vectors.length).toBeGreaterThan(0)
  })

  for (const v of file.vectors) {
    it(v.name, async () => {
      const { action, ...extras } = v.event
      const pre = chainInput(v.prevHash, action, extras, v.sessionId, v.timestamp)
      expect(pre).toBe(v.preimage)
      expect(await sha256(pre)).toBe(v.sha256)
    })
  }
})

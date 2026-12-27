import { z } from 'zod'
import { gate, type GateResult } from './security'
import { INTEGRITY_STATES, type IntegrityState } from './integrity'

const identifier = z.string().regex(/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,95}$/)
const prose = z.string().max(1200).refine(value =>
  !Array.from(value).some(c => c !== '\n' && /[\p{Cc}\p{Cf}]/u.test(c)))
const base = {
  log: z.literal('session-hud'),
  target: identifier,
  state: z.enum(['ratified','asserted','blocked','validated','pending_evidence']),
  digest: z.string().regex(/^[a-f0-9]{64}$/),
  epoch: z.number().int().nonnegative().safe(),
  checks: z.number().int().min(0).max(10000),
  corrections: z.number().int().min(0).max(10000),
}
const Snapshot = z.object({ ...base, schema: z.literal('session-hud/stele-review/v1') }).strict()
const Narrative = z.object({
  ...base, schema: z.literal('session-hud/stele-review/v2'),
  root: identifier, draft: prose, canCorrect: z.boolean(),
  history: z.array(z.object({
    id: identifier, state: identifier, narrative: prose,
  }).strict()).min(1).max(5),
}).strict().refine(row => row.history.at(-1)?.id === row.target &&
  new Set(row.history.map(r => r.id)).size === row.history.length &&
  (!row.canCorrect || ['asserted','validated','ratified'].includes(row.state)))
export type Review = z.infer<typeof Snapshot> | z.infer<typeof Narrative>

export function readReview(input: string, report?: (r: GateResult) => void): Review | null {
  if (input.length > 48000 || new TextEncoder().encode(input).length > 48000) return null
  try {
    const result = z.union([Snapshot, Narrative]).safeParse(JSON.parse(input))
    if (!result.success) return null
    const row = result.data
    if ('history' in row) {
      const verdict = gate([...row.history.map(r => r.narrative),row.draft].join('\n'))
      report?.(verdict)
      if (verdict.blocked) return null
    }
    return row
  } catch { return null }
}

// The host treats this as untrusted text. No action, authority or credentials.
export function propose(row: Review, text: string, context: string, state: IntegrityState,
  report: (r: GateResult) => void) {
  if (!('history' in row) || !row.canCorrect || !INTEGRITY_STATES[state].allowsPatchApplication ||
      !['asserted','validated','ratified'].includes(row.state)) return null
  if (!text.trim() || !prose.safeParse(text).success || !prose.safeParse(context).success) return null
  const verdict = gate([text,context].join('\n'))
  report(verdict)
  if (verdict.blocked) return null
  return {
    schema:'stele/hud-draft/v1', log:row.log, root:row.root, target:row.target,
    epoch:row.epoch, digest:row.digest, text:text.trim(), context:context.trim(),
  }
}

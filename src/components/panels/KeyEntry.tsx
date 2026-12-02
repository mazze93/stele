// === BYOK STOPGAP KEY ENTRY ===
// ADR 0004, amendment 2026-12-02. A browser-held key breaks the key-custody
// rule ("no long-lived credential where uncontrolled code can run"); the owner
// approved it only as a labelled stopgap. So this component says so plainly,
// and the panels that use it clear the key after each call, success or failure.
//
// The key never touches storage: it lives in App state for one call. This
// component keeps only the unconfirmed input, and clears that on confirm so the
// typed value does not linger in a second place.

import { useState } from 'react'

interface Props {
  onSetApiKey: (key: string) => void
}

export const STOPGAP_NOTICE =
  'Stopgap: your key is held in this tab for one call, then cleared, so you paste it again each time. ' +
  'It is never logged or saved, but any script running in this page could read it while it is held. ' +
  'A safer route is recorded in ADR 0004.'

export function KeyEntry({ onSetApiKey }: Props) {
  const [keyInput, setKeyInput] = useState('')
  const ready = keyInput.trim().length > 0

  function confirm() {
    if (!ready) return
    onSetApiKey(keyInput.trim())
    setKeyInput('')
  }

  return (
    <div style={box}>
      <p style={sHead}>API KEY FOR ONE CALL</p>
      <p style={{ ...hint, marginTop:'8px', marginBottom:'16px' }}>{STOPGAP_NOTICE}</p>
      <div style={{ display:'flex', gap:'8px' }}>
        <input
          type="password"
          aria-label="Anthropic API key, used for one call"
          value={keyInput}
          onChange={e => setKeyInput(e.target.value)}
          onKeyDown={e => { if (e.key === 'Enter') confirm() }}
          placeholder="sk-ant-..."
          autoComplete="off"
          spellCheck={false}
          style={field}
        />
        <button onClick={confirm} disabled={!ready} style={{ ...button, opacity: ready ? 1 : 0.4 }}>
          Confirm
        </button>
      </div>
    </div>
  )
}

const box:    React.CSSProperties = { padding:'16px', background:'var(--surface)', border:'1px solid var(--border-color)', borderRadius:'4px' }
const sHead:  React.CSSProperties = { fontFamily:'var(--mono-font)', fontSize:'8px', letterSpacing:'0.12em', textTransform:'uppercase', color:'var(--vellum-faint)', margin:0 }
const hint:   React.CSSProperties = { fontFamily:'var(--mono-font)', fontSize:'10px', color:'var(--vellum-faint)', margin:0, lineHeight:1.6 }
const field:  React.CSSProperties = { flex:1, background:'var(--cipher)', border:'1px solid var(--border-color)', borderRadius:'3px', color:'var(--vellum)', fontFamily:'var(--mono-font)', fontSize:'11px', padding:'8px 10px' }
const button: React.CSSProperties = { padding:'8px 16px', background:'transparent', border:'1px solid var(--teal)', borderRadius:'3px', cursor:'pointer', fontFamily:'var(--mono-font)', fontSize:'11px', color:'var(--teal)', touchAction:'manipulation' }

import { useEffect, useEffectEvent, useRef, useState } from 'react'
import { readReview, propose, type Review } from '@/lib/hud-review'
import type { DirectiveState } from '@/lib/types'
import type { GateResult } from '@/lib/security'
import { INTEGRITY_STATES } from '@/lib/integrity'
import { PROJECTS } from '@/data/projects'

type Props = { state: DirectiveState; onGateResult: (r: GateResult) => void }
type Host = { webkit?: { messageHandlers?: { hudDraft?: { postMessage: (value: string) => void } } } }
const fieldStyle = { width:'100%', color:'var(--vellum)', background:'var(--cipher)', border:'1px solid var(--border-color)', padding:8 }
const fields = ['identity','philosophy','buildSequencing','unstatedConstraints'] as const

export function HudReview({state,onGateResult}: Props) {
  const [entry,setEntry] = useState<Review | null>(null)
  const [open,setOpen] = useState(false)
  const [text,setText] = useState('')
  const [context,setContext] = useState('')
  const [message,setMessage] = useState('')
  const bridge = (window as Host).webkit?.messageHandlers?.hudDraft
  const allowed = INTEGRITY_STATES[state.integrityState].allowsPatchApplication

  function load(raw: string) {
    const next = readReview(raw,onGateResult)
    setEntry(next)
    setText(next && 'draft' in next ? next.draft : '')
    setContext('')
    setMessage(next ? '' : 'Review unavailable. Check the format and integrity state.')
    setOpen(true)
  }
  const loadInitial = useEffectEvent(load)
  const request = useRef(0)
  useEffect(() => {
    const tag = document.querySelector<HTMLMetaElement>('meta[name="session-hud-review"]')
    if (!tag) return
    const payload = tag.content
    tag.remove()
    let raw = ''
    try {
      if (payload.length <= 64000) raw = new TextDecoder('utf-8',{fatal:true}).decode(
        Uint8Array.from(atob(payload), c => c.charCodeAt(0)))
    } catch { /* reject malformed metadata */ }
    queueMicrotask(() => loadInitial(raw))
  }, [])

  async function fromFile(file?: File) {
    if (!file) return
    const id = ++request.current
    let raw = ''
    try { if (file.size <= 48000) raw = new TextDecoder('utf-8',{fatal:true}).decode(await file.arrayBuffer()) } catch { /* invalid file */ }
    if (id === request.current) load(raw)
  }
  function send() {
    if (!entry) return
    const draft = propose(entry,text,context,state.integrityState,onGateResult)
    if (!draft) { setMessage('Proposal withheld. Check the text and integrity state.'); return }
    const body = JSON.stringify(draft)
    if (bridge) { bridge.postMessage(body); return }
    const url = URL.createObjectURL(new Blob([body],{type:'application/json'}))
    const link = document.createElement('a')
    link.href = url
    link.download = 'stele-draft.json'
    link.click()
    setTimeout(()=>URL.revokeObjectURL(url),1000)
    setMessage('Open Review tesserae in Session HUD and choose Import draft.')
  }
  const projects = PROJECTS.filter(project=>state.activeProjectIds.includes(project.id))
  return <section aria-label="Session HUD review" style={{position:'relative'}}>
    <button className="workspace-link" aria-expanded={open} onClick={()=>setOpen(!open)}>HUD {entry ? '◈' : '+'}</button>
    {open && <div className="workspace-card" style={{position:'fixed',right:12,top:54,width:'min(470px, 92vw)',padding:20,background:'var(--cipher)',border:'1px solid var(--border-color)',maxHeight:'85vh',overflow:'auto',overflowWrap:'anywhere',boxShadow:'0 8px 30px var(--cipher)'}}>
      <button style={{float:'right'}} className="workspace-link" onClick={()=>setOpen(false)}>Close</button>
      <h3>Session HUD · Stratum</h3>
      <p>Local snapshot. Review and approve changes in Session HUD.</p>
      {entry && <>
        <p><strong>{entry.target}</strong> · {entry.state}</p>
        <p>{entry.checks} validated checks · {entry.corrections} corrections · Epoch {entry.epoch}</p>
        <details><summary>Compare ledger digest</summary><code>{entry.digest}</code></details>
        {'history' in entry && <>
          <h4>Current decision</h4>
          <p style={{whiteSpace:'pre-wrap'}}>{entry.history.at(-1)?.narrative}</p>
          <details><summary>Earlier decisions in this chain</summary>
            {entry.history.slice(0,-1).map(r=><p key={r.id}><strong>{r.id} · {r.state}</strong><br/>{r.narrative}</p>)}
          </details>
          {allowed && entry.canCorrect && <>
            <h4>Propose a correction</h4>
            <label>Replacement wording<textarea aria-label="Replacement wording" rows={5} maxLength={1200} value={text} style={fieldStyle} onChange={event=>setText(event.target.value)}/></label>
            <p>Only the replacement can be submitted to Stratum. Project context stays separate.</p>
            {projects.length>0 && <details><summary>Review active project narratives</summary>
              {projects.map(p=><div key={p.id}><h4>{p.label}</h4>
                {fields.map(field=>{
                  const value = state.projectNarratives[p.id]?.[field] ?? p[field]
                  if (!value) return null
                  const note = p.label+' · '+field+'\n'+value
                  return <div key={field}><strong>{field}</strong><p>{value}</p>
                    <button className="workspace-link" disabled={note.length>1200} onClick={()=>setContext(note)}>Use as local note</button></div>
                })}
              </div>)}
            </details>}
            <label>Local project note (optional)<textarea aria-label="Local project note" rows={3} maxLength={1200} value={context} style={fieldStyle} onChange={event=>setContext(event.target.value)}/></label>
            <button className="workspace-link" disabled={!text.trim()} onClick={send}>{bridge ? 'Return draft to HUD' : 'Download draft'}</button>
          </>}
          {!allowed && <p>{state.integrityState} · proposals suspended</p>}
        </>}
        <button className="workspace-link" onClick={()=>{request.current++;setEntry(null);setText('');setContext('');setMessage('')}}>Clear snapshot</button>
      </>}
      {message && <p role="status">{message}</p>}
      {!bridge && <label style={{display:'block',marginTop:12}}>Load HUD snapshot
        <input type="file" accept=".json" onChange={event=>{void fromFile(event.target.files?.[0]);event.target.value=''}}/>
      </label>}
    </div>}
  </section>
}

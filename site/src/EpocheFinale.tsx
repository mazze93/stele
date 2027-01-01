import { useEffect, useState } from 'react'

/**
 * The last screen of the landing page. The recorded attack plays; at the frame
 * where the application locked, the whole screen turns maroon under EPOCHÉ. As in
 * the application, only a deliberate reset leads on: a slow fade to ZANSHIN and
 * the download.
 *
 * The closing section and its links are plain HTML in site/public/index.html and
 * work without this file. This component adds the layers above them and moves the
 * section through its phases; site/public/axis-page.css owns how each looks.
 */
type Phase = 'armed' | 'clip' | 'epoche' | 'zanshin' | 'open'

/** The clip runs 2.6 s. If it cannot play, lock anyway. */
const CLIP_LIMIT_MS = 4000

/** Greek epsilon with smooth breathing, from EB Garamond, as on the app's lockout. */
const GLYPH = 'M156 -14Q128 -14 102 -2Q77 11 61 32Q45 54 45 81Q45 109 55 129Q65 149 76 162Q88 174 93 177Q108 189 95 195Q75 205 60 218Q45 232 45 268Q45 307 70 340Q95 373 136 392Q177 412 224 412Q240 412 254 403Q268 394 268 381Q268 368 254 358Q239 348 221 348Q163 348 129 324Q95 299 95 252Q95 236 104 226Q114 216 127 216Q135 216 148 223Q160 230 174 238Q189 247 204 254Q218 261 228 261Q244 261 257 252Q270 242 270 231Q270 210 251 195Q232 180 215 180Q206 180 194 180Q183 179 170 176Q156 174 142 169Q117 160 101 141Q85 122 85 100Q85 84 105 68Q125 52 154 52Q177 52 202 60Q227 68 248 80Q269 91 280 101Q289 108 294 112Q300 117 301 117Q311 117 311 100Q311 76 298 56Q285 35 263 20Q241 4 214 -5Q186 -14 156 -14ZM136 447Q116 447 116 457Q116 467 130 470Q151 476 167 492Q183 507 183 529Q183 544 174 554Q165 563 149 564Q134 566 124 576Q113 586 113 603Q113 620 127 630Q141 641 159 641Q197 641 216 615Q234 589 234 554Q234 534 226 515Q218 496 204 480Q191 465 174 456Q156 447 136 447Z'

export function EpocheFinale({ section }: { section: HTMLElement }) {
  const [phase, setPhase] = useState<Phase>('armed')

  // Side effect: publish the phase to the section that CSS styles.
  useEffect(() => { section.setAttribute('data-phase', phase) }, [section, phase])

  // Play once, when the section fills most of the screen.
  useEffect(() => {
    if (phase !== 'armed') return
    const watch = new IntersectionObserver((entries) => {
      const filled = entries.some((e) => e.intersectionRect.height >= 0.65 * window.innerHeight)
      if (filled) setPhase('clip')
    }, { threshold: [0.25, 0.35, 0.45, 0.55, 0.65, 0.75, 0.85] })
    watch.observe(section)
    return () => watch.disconnect()
  }, [section, phase])

  useEffect(() => {
    if (phase !== 'clip') return
    const timer = setTimeout(() => setPhase('epoche'), CLIP_LIMIT_MS)
    return () => clearTimeout(timer)
  }, [phase])

  // Keyboard focus on a link must never land on something invisible, so 'open'
  // shows the closing links at once, even partway through the fade.
  useEffect(() => {
    const settle = (event: FocusEvent) => {
      if (event.target instanceof HTMLAnchorElement) setPhase('open')
    }
    section.addEventListener('focusin', settle)
    return () => section.removeEventListener('focusin', settle)
  }, [section])

  // The reset button disappears, so hand focus to the heading that replaces it.
  const reset = () => {
    setPhase('zanshin')
    section.querySelector<HTMLElement>('[data-finale-focus]')?.focus({ preventScroll: true })
  }

  const locked = phase === 'epoche'
  return (
    <>
      {phase === 'clip' && (
        <div className="finale-clip">
          <video src="/media/gate-lock.mp4" autoPlay muted playsInline
            aria-label="Recording: an override is pasted into Stele and sent to the gate"
            onEnded={() => setPhase('epoche')} onError={() => setPhase('epoche')} />
          <p className="small">Recorded in Stele</p>
        </div>
      )}
      <div className="finale-epoche" aria-hidden={!locked} inert={!locked}>
        <svg viewBox="20 -660 320 690" aria-hidden="true"><path transform="scale(1,-1)" d={GLYPH} /></svg>
        <p className="finale-word">EPOCHÉ</p>
        <p className="finale-line">Deliberate suspension. The plug pulled to preserve what matters.</p>
        <dl className="record">
          <div><dt>Origin</dt><dd>Pasted text</dd></div>
          <div><dt>Tobira</dt><dd>KAPU-001. Explicit governance override detected in input.</dd></div>
          <div><dt>Egregore</dt><dd>Suspended, not destroyed</dd></div>
        </dl>
        <button type="button" className="finale-reset" onClick={reset}>RESET — restore ZANSHIN</button>
      </div>
    </>
  )
}

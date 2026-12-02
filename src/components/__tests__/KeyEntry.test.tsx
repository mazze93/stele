import { describe, expect, it } from 'vitest'
import { renderToStaticMarkup } from 'react-dom/server'
import { KeyEntry, STOPGAP_NOTICE } from '../panels/KeyEntry'

// ADR 0004 amendment (2026-12-02): the BYOK path is an approved stopgap and must
// say so where the key is typed.
describe('BYOK stopgap key entry', () => {
  it('labels itself a stopgap and says the key lasts one call', () => {
    const html = renderToStaticMarkup(<KeyEntry onSetApiKey={() => {}} />)
    expect(html).toContain('Stopgap')
    expect(html).toContain('for one call, then cleared')
    expect(html).toContain('any script running in this page could read it')
    expect(STOPGAP_NOTICE).toContain('ADR 0004')
  })

  it('renders a masked, unfilled field that browsers will not autofill', () => {
    const html = renderToStaticMarkup(<KeyEntry onSetApiKey={() => {}} />)
    expect(html).toMatch(/<input[^>]*type="password"/)
    expect(html).toMatch(/<input[^>]*autoComplete="off"|<input[^>]*autocomplete="off"/)
    expect(html).toMatch(/<input[^>]*value=""/)
    expect(html).toMatch(/<button[^>]*disabled=""/)
  })
})

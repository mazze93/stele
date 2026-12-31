// Entry for /epoche-finale.js. integrity-story.js imports it only when a visitor
// nears the end of the page, so React costs nothing on first load.
import { createRoot } from 'react-dom/client'
import { EpocheFinale } from './EpocheFinale'

const section = document.querySelector<HTMLElement>('[data-finale]')
const mount = section?.querySelector<HTMLElement>('[data-finale-mount]')

// If the section is already on screen, leave it as it is: hiding a download
// somebody is looking at would be worse than skipping the sequence.
const onScreen = section !== null && section.getBoundingClientRect().top < window.innerHeight

if (section && mount && !onScreen) {
  createRoot(mount).render(<EpocheFinale section={section} />)
}

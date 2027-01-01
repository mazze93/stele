/* Editorial walkthrough of independent gate examples, not a running session.
   The examples are checked against the production gate by site/check-story.mjs.
   Without this file all four explanations stay readable and the field stays drawn. */

/* ---- The four states ---- */
(() => {
  const story = document.querySelector('[data-integrity-story]');
  if (!story) return;
  const scenes = [...story.querySelectorAll('[data-scene]')];
  // Headings become buttons here, so without this file there are no dead controls.
  const choices = [...story.querySelectorAll('[data-choice]')].map((heading) => {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = heading.textContent;
    heading.replaceChildren(button);
    return button;
  });
  const word = story.querySelector('[data-state-word]');
  const name = story.querySelector('[data-state-name]');
  const glow = story.querySelector('[data-glow]');
  const motion = window.matchMedia('(prefers-reduced-motion: reduce)');

  // How far the field bends in each state: 0 is a clean circle, 1 is fully drawn in.
  const PULL = [0, 0.3, 0.65, 1];
  const BEND_MS = 600;

  // Each line ships with two shapes that share one command structure, so any
  // shape in between is the same path with its numbers interpolated.
  const numbers = (d) => d.match(/-?\d+(?:\.\d+)?/g).map(Number);
  const lines = [...story.querySelectorAll('path[data-rest]')].map((path) => ({
    path,
    rest: numbers(path.dataset.rest),
    drawn: numbers(path.getAttribute('d')),
    commands: path.getAttribute('d'),
  }));

  let pull = 1;
  let frame = 0;

  function draw(value) {
    pull = value;
    for (const { path, rest, drawn, commands } of lines) {
      let i = 0;
      path.setAttribute('d', commands.replace(/-?\d+(?:\.\d+)?/g, () => {
        const at = rest[i] + (drawn[i] - rest[i]) * value;
        i += 1;
        return at.toFixed(1);
      }));
    }
    glow.setAttribute('opacity', value.toFixed(3));
  }

  function bendTo(target) {
    cancelAnimationFrame(frame);
    if (motion.matches) { draw(target); return; }
    const from = pull;
    const start = performance.now();
    const step = (now) => {
      const t = Math.min(1, Math.max(0, (now - start) / BEND_MS));
      draw(from + (target - from) * (1 - (1 - t) ** 3));
      if (t < 1) frame = requestAnimationFrame(step);
    };
    frame = requestAnimationFrame(step);
  }

  function show(index) {
    scenes.forEach((scene, i) => { scene.classList.toggle('chosen', i === index); });
    choices.forEach((choice, i) => { choice.setAttribute('aria-pressed', String(i === index)); });
    word.textContent = choices[index].textContent;
    name.textContent = scenes[index].dataset.scene;
    bendTo(PULL[index]);
  }

  choices.forEach((choice, i) => choice.addEventListener('click', () => show(i)));
  show(3); // The first impression is deliberate suspension.
})();

/* ---- The last screen ----
   A React component, fetched only when a visitor nears the end. If it cannot
   load, or Reduce Motion is on, the closing section stays as plain HTML. */
(() => {
  const section = document.querySelector('[data-finale]');
  if (!section || !('IntersectionObserver' in window)) return;
  if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  const near = new IntersectionObserver((entries) => {
    if (!entries.some((entry) => entry.isIntersecting)) return;
    near.disconnect();
    import('/epoche-finale.js').catch(() => { /* The section already works without it. */ });
  }, { rootMargin: '1600px 0px' });
  near.observe(section);
})();

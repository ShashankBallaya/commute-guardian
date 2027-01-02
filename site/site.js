// Dark or light, the voice buttons, and the dot that rides down the line.
const root = document.documentElement;
const light = document.querySelector('.light');
const themed = () => light.setAttribute('aria-label', root.dataset.theme === 'dark' ? 'Use the light screen' : 'Use the dark screen');
themed();
light.addEventListener('click', () => {
  root.dataset.theme = root.dataset.theme === 'dark' ? 'light' : 'dark';
  try { localStorage.setItem('theme', root.dataset.theme); } catch {}
  themed();
});

let voice, pressed;
const stop = () => {
  voice?.pause();
  if (pressed) { delete pressed.dataset.playing; pressed.querySelector('span:last-child').textContent = pressed.dataset.label; }
  voice = pressed = null;
};
for (const b of document.querySelectorAll('[data-voice]')) {
  const word = b.querySelector('span:last-child');
  b.dataset.label = word.textContent;
  b.addEventListener('click', () => {
    const again = pressed === b;
    stop();
    if (again) return;
    pressed = b; b.dataset.playing = ''; word.textContent = 'Stop';
    const mine = voice = new Audio(`/audio/${b.dataset.voice}.m4a`);
    mine.onended = () => voice === mine && stop();
    mine.play().catch(() => { if (voice === mine) { stop(); word.textContent = 'Could not play'; } });
  });
}

const ride = document.querySelector('.ride');
if (ride) {
  const rail = ride.querySelector('.rail'), gone = rail.querySelector('b'), you = ride.querySelector('.you');
  const end = ride.querySelector('.node.end');
  let length = 0, asked = false;
  const move = () => {
    asked = false;
    const at = Math.min(length, Math.max(0, innerHeight * .45 - ride.getBoundingClientRect().top));
    gone.style.transform = `scaleY(${length ? at / length : 0})`;
    you.style.transform = `translateY(${at}px)`;
  };
  const ask = () => { if (!asked) { asked = true; requestAnimationFrame(move); } };
  const measure = () => {
    length = end.getBoundingClientRect().top + end.offsetHeight / 2 - ride.getBoundingClientRect().top;
    rail.style.height = `${length}px`; ask();
  };
  new ResizeObserver(measure).observe(ride);
  addEventListener('scroll', ask, { passive: true });
  addEventListener('resize', measure);
}

const links = [...document.querySelectorAll('.toc a')];
if (links.length) {
  const heads = links.map((a) => document.querySelector(a.hash));
  const mark = () => {
    const bottom = innerHeight + scrollY >= document.body.scrollHeight - 4;
    let n = bottom ? heads.length - 1 : 0;
    if (!bottom) heads.forEach((h, i) => { if (h.getBoundingClientRect().top < innerHeight * .35) n = i; });
    links.forEach((a, i) => i === n ? a.setAttribute('aria-current', 'true') : a.removeAttribute('aria-current'));
  };
  addEventListener('scroll', mark, { passive: true }); mark();
}

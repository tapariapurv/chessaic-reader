const $ = (s, el = document) => [...el.querySelectorAll(s)];

// Board looks: every one is a screenshot, stacked and cross-faded.
const stage = $('.stage')[0], looks = $('[data-look]');
const pics = { blue: $('img', stage)[0] };
pics.blue.classList.add('on');
function load(b) {
  const k = b.dataset.look;
  if (!pics[k]) {
    const i = pics[k] = new Image(1100, 1081);
    i.src = `look-${k}.webp`; i.alt = '';
    stage.append(i);
  }
  return pics[k];
}
looks.forEach(b => {
  b.onpointerenter = b.onfocus = () => load(b);
  b.onclick = async () => {
    const pic = load(b);
    looks.forEach(x => x.setAttribute('aria-pressed', x === b));
    await pic.decode().catch(() => {});
    if (b.getAttribute('aria-pressed') !== 'true') return;
    Object.values(pics).forEach(p => { p.classList.toggle('on', p === pic); p.alt = p === pic ? `The board in ${b.textContent}` : ''; });
  };
});

const copy = $('#copy')[0];
copy.onclick = async () => {
  try { await navigator.clipboard.writeText($('.term pre')[0].textContent); copy.textContent = 'Copied'; }
  catch { getSelection().selectAllChildren($('.term pre')[0]); copy.textContent = 'Press ⌘C'; }
  setTimeout(() => copy.textContent = 'Copy', 1600);
};

// Things below the fold rise in once.
if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
  const io = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) { e.target.classList.remove('wait'); io.unobserve(e.target); } }), { rootMargin: '0px 0px -8% 0px' });
  $('section h2, section p, section .shot, dl > div, .looks, .stage, .term').forEach(el => { if (el.getBoundingClientRect().top > innerHeight) { el.classList.add('rise', 'wait'); io.observe(el); } });
}

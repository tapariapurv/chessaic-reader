const $ = s => document.querySelector(s), el = (t, p) => Object.assign(document.createElement(t), p);
const uri = (set, k) => 'data:image/svg+xml,' + encodeURIComponent(ART[set][k]).replace(/'/g, '%27');
const THEMES = { Wood: ['#e6c795', '#a5683c'], Blue: ['#dee5ec', '#7f9bb8'], Walnut: ['#f0dcbc', '#b1845c'], Green: ['#eceed8', '#779a5b'], Grey: ['#e2e2e4', '#9a9ca3'], Ivory: ['#f6eedd', '#cfae83'] };
const SETS = ['Classic', 'Modern', 'Wood', 'Wood Modern', 'Blue'];
const board = $('#board'), still = matchMedia('(prefers-reduced-motion: reduce)').matches;
let set = 'Classic', game, main, own, onOwn, ply, men = [], flipped = false, timer = 0;

// A line is a list of steps: { p: position after the move, m: move, s: notation }. Step 0 is the start.
const step = (p, m) => ({ p: Chess.play(p, m), m, s: Chess.san(p, m) });
const path = () => onOwn ? [...main.slice(0, own.at + 1), ...own.steps] : main;
const spot = s => { const v = flipped ? 63 - s : s; return `translate(${(v & 7) * 100}%,${(v >> 3) * 100}%)`; };

function open(i) {
  game = GAMES[i]; main = [{ p: Chess.start() }]; own = null; onOwn = false;
  for (const s of game[5].split(' ')) { const p = main.at(-1).p; main.push(step(p, Chess.read(p, s))); }
  $('#title').textContent = `${game[0].split(',')[0]} – ${game[1].split(',')[0]}, ${game[2]} ${game[3]}`;
  [...$('#games').children].forEach((b, j) => b.toggleAttribute('aria-current', i == j));
  show(0);
}
function show(n) {
  ply = Math.max(0, Math.min(path().length - 1, n));
  if (ply == path().length - 1) play(false);
  draw(); notation();
  const { p } = path()[ply], done = !Chess.moves(p).length;
  $('#status').textContent = done ? 'Checkmate. Open another game under Games.' : `${p.w ? 'White' : 'Black'} to move. Drag a piece to try your own idea.`;
}
function draw() {
  const at = path()[ply], left = [...at.p.b], keep = [], loose = [];
  for (const o of men) if (left[o.s] == o.k) { left[o.s] = '.'; keep.push(o); } else loose.push(o);
  left.forEach((k, s) => {
    if (k == '.') return;
    // Prefer the piece that made this move, so the right rook or knight slides.
    let i = loose.findIndex(o => o.k == k && at.m && at.m[1] == s && at.m[0] == o.s); if (i < 0) i = loose.findIndex(o => o.k == k);
    const o = i < 0 ? { k, e: board.appendChild(el('i')) } : loose.splice(i, 1)[0];
    o.s = s; keep.push(o);
  });
  loose.forEach(o => { o.e.style.opacity = 0; setTimeout(() => o.e.remove(), 200); });
  men = keep;
  for (const o of men) { o.e.style.backgroundImage = `url('${uri(set, o.k)}')`; o.e.style.transform = spot(o.s); }
  board.querySelectorAll('u,s').forEach(e => e.remove());
  if (at.m) at.m.slice(0, 2).forEach(s => mark('u', s));
}
function mark(tag, s, cls = '') { const e = el(tag, { className: cls }); e.style.transform = spot(s); board.prepend(e); }
function notation() {
  const box = $('#moves'), line = (steps, from, mine) => steps.map((x, i) => {
    const n = from + i, no = n % 2 ? `${(n + 1) / 2}.` : i ? '' : `${n / 2}...`;
    return `<button data-n="${n}" data-own="${+mine}"${onOwn == mine && ply == n || !mine && onOwn && ply == n && n <= own.at ? ' aria-current="true"' : ''}>${no}${x.s}</button>`;
  }).join(' ');
  let html = line(main.slice(1), 1, false);
  if (own) { const cut = own.at + 1, end = Math.min(cut, main.length - 1); html = line(main.slice(1, end + 1), 1, false) + `<span class="own">[${line(own.steps, cut, true)}]</span>` + line(main.slice(end + 1), end + 1, false); }
  box.innerHTML = `<h3>${game[0]} – ${game[1]}</h3><p>${game[2]}, ${game[3]}</p>${html} <b>${game[4]}</b>`;
  const now = box.querySelector('[aria-current]');
  box.scrollTop = now ? now.offsetTop - box.clientHeight / 2 : 0;
}
function move(a, z) {
  const line = path(), p = line[ply].p, m = Chess.moves(p).find(m => m[0] == a && m[1] == z);
  if (!m) return false;
  const x = step(p, m);
  if (line[ply + 1]?.s != x.s) {
    if (onOwn && ply > own.at) own.steps = [...own.steps.slice(0, ply - own.at), x];
    else if (main[ply + 1]?.s == x.s) onOwn = false;
    else { own = { at: ply, steps: [x] }; onOwn = true; }
  }
  show(ply + 1); return true;
}
function play(on) {
  clearInterval(timer); timer = on ? setInterval(() => show(ply + 1), 1300) : 0;
  $('#play path').setAttribute('d', on ? 'M6 5h4v14H6zM14 5h4v14h-4z' : 'M7 5v14l11-7z');
}
const by = n => () => { play(false); show(n()); };
$('#start').onclick = by(() => 0); $('#back').onclick = by(() => ply - 1); $('#next').onclick = by(() => ply + 1);
$('#play').onclick = () => { if (!timer && ply == path().length - 1) show(0); play(!timer); };
$('#flip').onclick = () => { flipped = !flipped; draw(); };
$('#demo').onkeydown = e => { const d = { ArrowLeft: -1, ArrowRight: 1 }[e.key]; if (d && e.target.tagName != 'SELECT') { e.preventDefault(); play(false); show(ply + d); } };
$('#moves').onclick = e => { const b = e.target.closest('button'); if (b) { play(false); onOwn = b.dataset.own == 1; show(+b.dataset.n); } };
document.querySelectorAll('.seg button').forEach(b => b.onclick = () => {
  document.querySelectorAll('.seg button').forEach(x => { const on = x == b; x.setAttribute('aria-pressed', on); $('#' + x.dataset.tab).hidden = !on; });
});

// Drag a piece, or click it and then its square.
let from = -1, held = null;
const under = e => { const r = board.getBoundingClientRect(), f = Math.floor((e.clientX - r.x) / r.width * 8), k = Math.floor((e.clientY - r.y) / r.height * 8); return f < 0 || f > 7 || k < 0 || k > 7 ? -1 : flipped ? 63 - k * 8 - f : k * 8 + f; };
board.onpointerdown = e => {
  play(false);
  const s = under(e), { p } = path()[ply], was = from;
  from = -1;
  if (was >= 0 && was != s && move(was, s)) return;
  draw();
  const go = Chess.moves(p).filter(m => m[0] == s);
  if (!go.length || was == s) return;
  from = s; held = men.find(o => o.s == s); board.setPointerCapture(e.pointerId);
  mark('u', s); new Set(go.map(m => m[1])).forEach(z => mark('s', z, p.b[z] == '.' ? '' : 'take'));
};
board.onpointermove = e => {
  if (!held) return;
  const r = board.getBoundingClientRect(), c = r.width / 8;
  held.e.classList.add('held'); held.e.style.transform = `translate(${e.clientX - r.x - c / 2}px,${e.clientY - r.y - c / 2}px) scale(1.08)`;
};
board.onpointerup = board.onpointercancel = e => {
  if (!held) return;
  const o = held, s = under(e), a = from; held = null; o.e.classList.remove('held');
  if (e.type == 'pointerup' && s != a) { from = -1; if (!move(a, s)) draw(); } else o.e.style.transform = spot(o.s);
};

GAMES.forEach((g, i) => { const b = el('button', { innerHTML: `${g[0]} – ${g[1]}<span>${g[2]}, ${g[3]}</span>` }); b.onclick = () => { open(i); $('.seg button').click(); play(!still); }; $('#games').append(b); });

// Piece sets and board colours: the pickers in the window and the big rank stay in step.
function dress(name) {
  set = name; $('#set').value = name; draw();
  document.querySelectorAll('#rank img').forEach(e => e.src = uri(set, e.dataset.k));
  document.querySelectorAll('.mini img').forEach(e => e.src = uri(set, e.dataset.k));
  [...$('#sets').children].forEach(b => b.setAttribute('aria-pressed', b.textContent == name));
}
function paint(name) {
  $('#theme').value = name; ['--light', '--dark'].forEach((v, i) => document.documentElement.style.setProperty(v, THEMES[name][i]));
  [...$('#themes').children].forEach(b => b.setAttribute('aria-pressed', b.title == name));
}
[...'rnbqkbnrRNBQKBNR'].forEach((k, i) => { const d = el('div'), im = el('img', { alt: '' }); im.dataset.k = k; im.style.setProperty('--i', i % 8); d.append(im); $('#rank').append(d); });
SETS.forEach(n => { $('#set').append(el('option', { textContent: n })); const b = el('button', { textContent: n }); b.onclick = () => dress(n); $('#sets').append(b); });
Object.entries(THEMES).forEach(([n, [a, z]]) => { $('#theme').append(el('option', { textContent: n })); const b = el('button', { title: n, ariaLabel: n + ' board' }); b.style.cssText = `--a:${a};--b:${z}`; b.onclick = () => paint(n); $('#themes').append(b); });
$('#set').onchange = e => dress(e.target.value); $('#theme').onchange = e => paint(e.target.value);

// Sample files.
const rows = (head, list) => `<table><tr>${head.map(h => `<th>${h}</th>`).join('')}</tr>${list.map(r => `<tr>${r.map(c => `<td>${c}</td>`).join('')}</tr>`).join('')}</table>`;
const FILES = [
  ['Famous Games.cbh', '#0b6b4f', () => `<div><h3>A database opens as a game list</h3><p>Comments, variations and coloured arrows included.</p>${rows(['White', 'Black', 'Event', 'Year'], GAMES.map(g => [g[0], g[1], g[2], g[3]]))}</div>`],
  ['Najdorf Course.exe', '#8a3b1c', () => `<div><h3>A trainer unpacks itself</h3><p>The EXE is read like an archive. It is never run.</p>${rows(['Chapter', 'Kind'], [['Introduction', 'Video'], ['The main line', 'Video'], ['Model games', 'Games'], ['Test yourself', 'Training']])}</div>`],
  ['Endgames.iso', '#1f4e8c', () => `<div><h3>A disc installs in one drop</h3><p>The courses on it join your library.</p>${rows(['On the disc', 'Kind'], [['Rook endings', 'Course'], ['Pawn endings', 'Course'], ['Endgame studies', 'Database']])}</div>`],
  ['Lesson 4.wmv', '#6a3d86', () => `<div class="film"><div class="mini">${[...'.k...p..P.K...R.'].map(k => k == '.' ? '<span></span>' : `<img alt="" data-k="${k}" src='${uri(set, k)}'>`).join('')}</div><div class="time">4:12<hr>12:30</div></div>`],
  ['Openings.ctg', '#7a5a12', () => `<div><h3>A book shows what gets played</h3><p>It follows the board, move by move.</p>${rows(['Move', 'How often'], [['e4', 46], ['d4', 36], ['Nf3', 10], ['c4', 7]].map(([m, n]) => [m, `<meter max="50" value="${n}">${n}</meter>`]))}</div>`],
];
function file(i) {
  $('#fname').textContent = FILES[i][0]; $('#fbody').innerHTML = FILES[i][2]();
  [...$('.icons').children].forEach((b, j) => b.setAttribute('aria-pressed', i == j));
}
FILES.forEach(([n, c], i) => { const b = el('button', { innerHTML: `<i class="doc" style="--c:${c};font-style:normal">${n.split('.').pop()}</i><span>${n}</span>` }); b.onclick = () => file(i); $('.icons').append(b); });
$('#copy').onclick = async e => { await navigator.clipboard.writeText($('.term pre').textContent); e.target.textContent = 'Copied'; setTimeout(() => e.target.textContent = 'Copy', 1500); };

open(0); dress('Classic'); paint('Wood'); file(0);
if (!still) play(true);

// The coach beyond the review: his voice, sharing, finding the better move, puzzles, progress, practice, endgames, simple mode, search and the tour.
Object.assign(ICONS, { sound: 'M4 9v6h4l5 4V5L8 9zM16.5 9a4 4 0 010 6M19 6.5a8 8 0 010 11', mute: 'M4 9v6h4l5 4V5L8 9zM17 10l4 4M21 10l-4 4', share: 'M12 15V4M8 8l4-4 4 4M5 12v8h14v-8' })

// ——— Voice
const sayMove = s => s.replace(/O-O-O/g, 'castles long').replace(/O-O/g, 'castles').replace(/\b([KQRBN])?([a-h]?[1-8]?)(x?)([a-h])([1-8])(=[QRBN])?([+#])?/g, (_, p, from, x, f, r, q, c) => [{ K: 'king', Q: 'queen', R: 'rook', B: 'bishop', N: 'knight' }[p], from, x && 'takes', f.toUpperCase() + ' ' + r, q && 'promotes', { '+': 'check', '#': 'mate' }[c]].filter(Boolean).join(' '))
let spoken; function speak(key, text) { if (!pref('voice', false) || key === spoken) return; spoken = key; speechSynthesis.cancel(); const u = new SpeechSynthesisUtterance(sayMove(text)); u.lang = 'en-US'; speechSynthesis.speak(u) }
const voiceButton = () => { const on = pref('voice', false), t = on ? 'Turn the coach’s voice off' : 'Hear the coach'; return h('button.ib', { type: 'button', title: t, 'aria-label': t, 'data-k': 'voice', onclick: () => { setPref('voice', !on); spoken = null; speechSynthesis.cancel(); X.panel?.update('voice') } }, icon(on ? 'sound' : 'mute')) }
addEventListener('pagehide', () => speechSynthesis.cancel())

// ——— What the coach remembers: reviewed games and puzzles
const DAYS = [0, 1, 3, 7, 16], isDue = p => p.box < DAYS.length && p.due <= Date.now()   // right five times in a row: solved for good
const idOf = s => { let a = 5381; for (const c of s) a = (a * 33 ^ c.charCodeAt(0)) >>> 0; return a.toString(36) + s.length.toString(36) }
const HABITS = [['open', /Leaves the/, 'pieces left where they can be taken'], ['mated', /Allows mate/, 'mates allowed'], ['mate', /There was mate/, 'mates missed'], ['material', /Passes up/, 'chances to win material missed']]
const mine = n => !!n && (n === 'You' || pref('myNames', []).includes(n.toLowerCase())), addName = n => n && !mine(n) && setPref('myNames', [...pref('myNames', []), n.toLowerCase()])
const mySide = x => mine(x.white) ? 0 : mine(x.black) ? 1 : null
/** Keeps a finished review of one of the reader's games, and makes puzzles of its mistakes. */
async function keepReview(X) {
  const s = mySide(X.st.header), r = X.review, path = X.st.main.filter(i => i); if (s == null || !r || r.entries.length !== path.length) return
  const x = X.st.header, games = {}, puzzles = {}, own = r.entries.filter(e => e.black === !!s); if (own.length < 5) return
  games[idOf(x.white + x.black + r.entries.map(e => e.u).join(''))] = { at: Date.now(), date: x.date, white: x.white, black: x.black, side: s, result: x.result, accuracy: r.accuracy[s], rating: r.rating[s], phases: r.phases.map(p => p.v[s]), kinds: r.kinds.map(k => k.n[s]), habits: HABITS.map(([, q]) => own.filter(e => q.test(e.say)).length) }
  r.entries.forEach((e, i) => { const v = X.verdicts?.[i]; if (e.black !== !!s || e.kind < 6 || e.kind > 8 || !v?.move) return; const fen = X.n(X.n(path[i]).p).f; puzzles[fen.split(' ').slice(0, 4).join(' ')] = { fen, best: v.move, chance: wins(v), played: X.n(path[i]).s, from: `${x.white || 'White'} – ${x.black || 'Black'}`, box: 0, due: Date.now() } })
  await A.coach({ games, puzzles })
}
let referee; const judgeOne = async fen => { referee ??= Engine(null, { threads: 1, hash: 32 }); try { return await (await referee).go({ fen, ms: 600 }) } catch (e) { referee = null; throw e } }
/** Is this move as good as the best one? Moves that come close count too. */
async function goodTry(fen, m, best, chance) { if (m.u === best) return true; const f = (await core('line', { fen, moves: [m.u] })).fen, v = await judgeOne(f); if (!v) return false; const s = fen.split(' ')[1] === 'b' ? -1 : 1; return (chance - wins(v)) * s < .03 }
const arrowOf = (u, c = ARROW.g) => [[sqOf(u), sqOf(u.slice(2)), c]]

// ——— Find the better move, inside the review
const isSlip = e => e && e.kind >= 5 && e.kind <= 8
const spoiler = s => s.replace(/\s?\S+ was best\.$/, '').replace(/ with \S+\.?$/, '.')
/** The coach's part while a better move is looked for; X.find = {i, done}. */
const Finder = {
  async start(X, path, i) { await X.go(i ? path[i - 1] : 0); X.find = { i, say: null }; X.panel.update('find'); X.onMove = async m => {
    const f = X.find, v = X.verdicts?.[i]; if (!f || f.done) { X.B.redraw(); return true }
    if (m.u === X.n(path[i]).u) f.say = `${fig(m.s)} is what was played. Look for something else.`
    else if (await goodTry(X.fen(), m, v.move, wins(v))) return await Finder.tell(X, path, `Yes, ${m.s}! ${m.u === v.move ? 'That is the best move.' : 'That is just as good.'}`, m.u), true
    else f.say = `${m.s} is not it. Have another look.`
    X.B.redraw(); X.panel.update('find'); return true } },
  async tell(X, path, say, u) { const v = X.verdicts?.[X.find.i]; if (!u) { u = v.move; const m = X.legal.find(k => k.u === u); say = `The best move is ${m?.s || u}.` } X.find.done = true; X.find.say = say; (X.found ??= new Set()).add(path[X.find.i]); X.B.set({ best: arrowOf(u) }, false); X.B.redraw(); X.panel.update('find') },
  stop(X) { if (X.find) { X.find = null; X.onMove = null } }
}

// ——— Sharing
const saveBytes = async (name, blob) => { const b = new Uint8Array(await blob.arrayBuffer()); if (await A.saveBytes(name.replace(/[\\/:*?"<>|]/g, ' '), b)) toast('Saved.') }
const pieceImages = async () => { const o = {}; await Promise.all([1, 2, 3, 4, 5, 6, 9, 10, 11, 12, 13, 14].map(async p => { let s = pieceSVG(p, pref('pieces', 'Classic')); if (!/xmlns=/.test(s)) s = s.replace('<svg', '<svg xmlns="http://www.w3.org/2000/svg"'); s = s.replace('<svg', '<svg width="160" height="160"'); const i = new Image; i.src = 'data:image/svg+xml,' + encodeURIComponent(s); await i.decode(); o[p] = i })); return o }
const FONT = '"Segoe UI Variable Display","Segoe UI",system-ui,sans-serif'
function text(c, s, x, y, size, o = {}) { c.font = `${o.w || 600} ${size}px ${FONT}`; c.fillStyle = o.c || '#f4f5f7'; c.textAlign = o.a || 'left'; c.textBaseline = 'middle'; c.fillText(s, x, y, o.max) }
async function shareSummary(X) {
  const r = X.review, x = X.st.header, W = 1080, H = 1230, k = h('canvas', { width: W, height: H }), c = k.getContext('2d'), im = await pieceImages(), box = (a, b, w, q, f, rad = 24) => { c.fillStyle = f; c.beginPath(); c.roundRect(a, b, w, q, rad); c.fill() }
  c.fillStyle = '#1c1d20'; c.fillRect(0, 0, W, H); box(60, 60, 960, 1090, '#26282c', 36); text(c, 'Game Review', 540, 122, 44, { a: 'center', w: 700 }); text(c, [x.event, x.date?.replace(/\.\?\?/g, ''), x.result].filter(Boolean).join('  ·  '), 540, 172, 24, { a: 'center', c: '#a0a5b0', w: 500, max: 860 })
  const v = X.verdicts?.map(wins); if (v?.length > 1) { c.save(); c.beginPath(); c.roundRect(110, 210, 860, 150, 18); c.clip(); c.fillStyle = '#3a3f47'; c.fillRect(110, 210, 860, 150); c.fillStyle = '#f4f4f2'; c.beginPath(); c.moveTo(110, 360); v.forEach((y, i) => c.lineTo(110 + i / (v.length - 1) * 860, 360 - y * 150)); c.lineTo(970, 360); c.fill(); c.restore() }
  for (const s of [0, 1]) { const m = s ? 800 : 280; box(m - 50, 390, 100, 100, s ? '#c7c7c7' : '#6b6b6b', 20); c.drawImage(im[s ? 9 : 1], m - 42, 398, 84, 84); text(c, (s ? x.black : x.white) || (s ? 'Black' : 'White'), m, 522, 28, { a: 'center', max: 380 }); [[r.accuracy[s]?.toFixed(1) ?? '–', 600], [String(r.rating[s] ?? '–'), 690]].forEach(([t, y]) => { box(m - 70, y - 33, 140, 66, s ? '#333' : '#f5f5f5', 16); text(c, t, m, y, 34, { a: 'center', w: 700, c: s ? '#fff' : '#111' }) }) }
  text(c, 'Accuracy', 540, 600, 25, { a: 'center', c: '#a0a5b0' }); text(c, 'Game Rating', 540, 690, 25, { a: 'center', c: '#a0a5b0' })
  ;[0, 1, 2, 5, 6, 7, 8].forEach((q, i) => { const y = 780 + i * 51; c.fillStyle = KIND[q]; c.beginPath(); c.arc(420, y, 18, 0, 7); c.fill(); text(c, r.kinds[q].symbol, 420, y + 1, 18, { a: 'center', w: 800, c: '#fff' }); text(c, r.kinds[q].name, 456, y, 26); for (const s of [0, 1]) text(c, String(r.kinds[q].n[s]), s ? 800 : 280, y, 30, { a: 'center', w: 700 }) })
  text(c, 'ChessAic Reader', 540, 1190, 24, { a: 'center', c: '#a0a5b0' }); await saveBytes(playersOf(x) + '.png', await new Promise(y => k.toBlob(y, 'image/png')))
}
/** Frames of one size and their times in hundredths of a second, as a GIF that repeats. */
function gif(W, H, frames) {
  const o = [], w16 = n => o.push(n & 255, n >> 8), pop = new Map(); for (const f of frames) for (let i = 0; i < f.d.length; i += 4) { const k = (f.d[i] >> 3) << 10 | (f.d[i + 1] >> 3) << 5 | f.d[i + 2] >> 3; pop.set(k, (pop.get(k) || 0) + 1) }
  const pal = [...pop].sort((a, b) => b[1] - a[1]).slice(0, 256).map(([k]) => [k >> 10, k >> 5 & 31, k & 31]), near = new Map(), pick = k => { let q = near.get(k); if (q == null) { let best = 1e9; const r = k >> 10, g = k >> 5 & 31, b = k & 31; pal.forEach((p, i) => { const d = (p[0] - r) ** 2 + (p[1] - g) ** 2 + (p[2] - b) ** 2; if (d < best) { best = d; q = i } }); near.set(k, q) } return q }
  o.push(...new TextEncoder().encode('GIF89a')); w16(W); w16(H); o.push(0xF7, 0, 0); for (let i = 0; i < 256; i++) o.push(...(pal[i] || [0, 0, 0]).map(v => v << 3 | v >> 2)); o.push(0x21, 0xFF, 11, ...new TextEncoder().encode('NETSCAPE2.0'), 3, 1, 0, 0, 0)
  for (const f of frames) {
    o.push(0x21, 0xF9, 4, 4); w16(f.t); o.push(0, 0, 0x2C); w16(0); w16(0); w16(W); w16(H); o.push(0, 8)
    let bits = 0, n = 0, size = 9, next = 258, dict = new Map(), buf = []; const put = c => { bits |= c << n; n += size; while (n >= 8) { buf.push(bits & 255); bits >>>= 8; n -= 8 } }
    put(256); let p = -1; for (let i = 0; i < f.d.length; i += 4) { const c = pick((f.d[i] >> 3) << 10 | (f.d[i + 1] >> 3) << 5 | f.d[i + 2] >> 3); if (p < 0) { p = c; continue } const k = p << 8 | c, q = dict.get(k); if (q != null) { p = q; continue } put(p); if (next < 4096) { dict.set(k, next++); if (next > (1 << size) && size < 12) size++ } else { put(256); dict = new Map; next = 258; size = 9 } p = c }
    put(p); put(257); if (n) buf.push(bits & 255); for (let i = 0; i < buf.length; i += 255) { const q = buf.slice(i, i + 255); o.push(q.length); for (const b of q) o.push(b) } o.push(0)
  }
  o.push(0x3B); return new Uint8Array(o)
}
async function shareMoment(X) {
  const path = X.st.main.filter(i => i), at = path.indexOf(X.node), e = X.review?.entries[at]; if (!e) return toast('Go to a move of the game first.')
  const S = 480, H = 560, Q = S / 8, k = h('canvas', { width: S, height: H }), c = k.getContext('2d', { willReadFrequently: true }), im = await pieceImages(), n = X.n(path[at]), was = X.n(n.p).f, [l, d] = THEMES[pref('board', 'Blue')] || THEMES.Blue, from = sqOf(n.u), to = sqOf(n.u.slice(2)), xy = s => X.B.flipped ? [(7 - (s >> 3)) * Q, (s & 7) * Q] : [(s >> 3) * Q, (7 - (s & 7)) * Q], frames = [], v = X.verdicts?.[at], ease = t => 1 - (1 - t) ** 3
  const draw = (fen, t, { slide, badge, arrow, label, hue } = {}) => {
    const b = readFEN(fen); for (let s = 0; s < 64; s++) { const [x, y] = xy(s); c.fillStyle = ((s >> 3) + (s & 7)) % 2 ? l : d; c.fillRect(x, y, Q, Q); if (badge && (s === from || s === to)) { c.fillStyle = KIND[e.kind] + '88'; c.fillRect(x, y, Q, Q) } }
    for (let s = 0; s < 64; s++) if (b[s] && !(slide != null && s === from)) c.drawImage(im[b[s]], ...xy(s), Q, Q)
    if (slide != null) { const a = xy(from), z = xy(to); c.drawImage(im[b[from]], a[0] + (z[0] - a[0]) * slide, a[1] + (z[1] - a[1]) * slide, Q, Q) }
    if (arrow) { const [a, z] = [sqOf(arrow), sqOf(arrow.slice(2))].map(s => xy(s).map(p => p + Q / 2)), g = Math.atan2(z[1] - a[1], z[0] - a[0]); c.strokeStyle = c.fillStyle = ARROW.g; c.lineWidth = 11; c.lineCap = 'round'; c.beginPath(); c.moveTo(...a); c.lineTo(z[0] - 24 * Math.cos(g), z[1] - 24 * Math.sin(g)); c.stroke(); c.beginPath(); c.moveTo(...z); for (const q of [-.5, .5]) c.lineTo(z[0] - 34 * Math.cos(g + q), z[1] - 34 * Math.sin(g + q)); c.fill() }
    if (badge) { const [x, y] = xy(to), p = [clamp(x + Q - 6, 18, S - 18), clamp(y + 6, 18, S - 18)]; c.fillStyle = KIND[e.kind]; c.beginPath(); c.arc(...p, 16, 0, 7); c.fill(); text(c, X.review.kinds[e.kind].symbol, ...p, 16, { a: 'center', w: 800, c: '#fff' }) }
    c.fillStyle = '#26282c'; c.fillRect(0, S, S, H - S); text(c, label, 18, S + 30, 23, { w: 700, max: S - 36, c: hue }); text(c, playersOf(X.st.header), 18, S + 59, 15, { c: '#a0a5b0', w: 500, max: S - 36 }); frames.push({ t, d: c.getImageData(0, 0, S, H).data })
  }
  const side = was.split(' ')[1] === 'w' ? 'White' : 'Black'; draw(was, 120, { label: side + ' to move' }); for (const t of [.25, .5, .75]) draw(was, 5, { slide: ease(t), label: side + ' to move' }); draw(n.f, 200, { badge: true, label: e.title })
  if (isSlip(e) && v?.move) { const s = (await core('line', { fen: was, moves: [v.move] })).s; draw(was, 260, { arrow: v.move, label: `Better was ${[].concat(s)[0]}` }) }
  await saveBytes(`${playersOf(X.st.header)} ${n.s.replace(/[+#=]/g, '')}.gif`, new Blob([gif(S, H, frames)]))
}

// ——— Practice by level
// ponytail: strength comes from how often a shallow search takes a lesser move; `wild` (centipawns) is the knob if a level feels off.
const LEVELS = { 800: { depth: 2, wild: 170 }, 1200: { depth: 5, wild: 75 }, 1600: { depth: 8, wild: 30 } }
async function levelMove(E, pos, level, dice = Math.random()) {
  const { depth, wild } = LEVELS[level], v = await E.go({ ...pos, depth, lines: 8 }); if (!v?.move) return v; const s = pos.fen.split(' ')[1] === 'b' ? -1 : 1
  const l = v.lines.filter(x => x.pv?.[0]).map(x => [x.pv[0], clamp((x.mate != null ? Math.sign(x.mate) * 900 : x.cp) * s, -900, 900)]); if (!l.length) return v
  const top = Math.max(...l.map(x => x[1])), w = l.map(x => Math.exp((x[1] - top) / wild)); let k = dice * w.reduce((a, b) => a + b), i = 0; while (i < l.length - 1 && (k -= w[i]) > 0) i++; await wait(350); return { ...v, move: l[i][0] }
}

// ——— Endgames against the tables
const ENDINGS = [['Queen against king', '8/8/8/4k3/8/8/8/3QK3 w', 'Push the king to the edge, then bring your own king closer.'], ['Rook against king', '8/8/8/4k3/8/8/8/R3K3 w', 'Shrink the box around the king and use the opposition.'], ['Two bishops', '8/8/8/4k3/8/8/8/2B1KB2 w', 'Drive the king into any corner.'], ['Bishop and knight', '8/8/8/4k3/8/8/8/2B1K1N1 w', 'Mate only works in a corner of the bishop’s colour.'],
  ['King and pawn: win', '4k3/8/4K3/4P3/8/8/8/8 w', 'Your king is ahead of the pawn. Win the key squares.'], ['King and pawn: hold', '8/8/8/4k3/4P3/4K3/8/8 b', 'Keep the opposition and the pawn will not pass.', 1], ['Lucena: build a bridge', '1K1k4/1P6/8/8/8/8/r7/2R5 w', 'Give your king shelter with the rook on the fourth rank.'], ['Philidor: hold the draw', '3k4/R7/8/3KP3/8/7r/8/8 b', 'Keep the king out with your rook on the sixth rank.', 1],
  ['Queen against pawn', '6K1/8/8/8/8/2k5/3p4/7Q w', 'Win time with checks and bring the king.'], ['Rook against pawn', '8/8/8/2pk4/8/8/5K2/R7 w', 'Your king has to come back in time.'], ['Queen against rook', '8/8/3k4/3r4/8/8/8/Q3K3 w', 'The hardest one: split the rook from its king.'], ['Réti’s draw', '7K/8/k1P5/7p/8/8/8/8 w', 'Chase two things at once.', 1]]
PANELS.Endgames = (X, el) => {
  const b = h('div.body'); el.append(b); let g = null, busyNow = false
  const you = () => (X.fen().split(' ')[1] === 'b') === g.black, val = t => t.result == null ? null : t.result * (you() ? 1 : -1)
  const pick = async i => { const [name, fen, tip, draw] = ENDINGS[i]; if (await X.fresh(() => core('new', { fen: fen + ' - - 0 1' })) === false) return; g = { i, name, tip, goal: draw ? 0 : 1, black: fen.endsWith('b'), moves: 0 }; X.side = 'Endgames'; X.match = g; X.B.flip(g.black); X.onMove = mine_; X.think(); await X.show('Endgames'); say() }
  const list = () => { const done = pref('endings', []); b.replaceChildren(h('h1', 'Endgame practice'), h('p.dim', 'Play the endings that decide games. The other side defends perfectly.'), h('div.tasks', ENDINGS.map(([n, , , d], i) => h('button.task', { type: 'button', onclick: () => attempt(() => pick(i)) }, icon(done.includes(i) ? 'check' : 'target', done.includes(i) ? HUE.g : HUE.b), h('span', h('b', n), h('small.dim', d ? 'Hold the draw' : 'Win')))))) }
  const say = (t, k, ...more) => b.replaceChildren(h('h1', { style: k ? `color:${HUE[k]}` : '' }, t || (g.goal ? 'Win this' : 'Hold the draw')), h('p', { 'aria-live': 'polite' }, h('b', g.name + '. '), g.tip), h('div.bar', ...more, btn('Start Again', () => pick(g.i)), btn('All Endgames', async () => { await X.fresh(() => core('new', {})); leave(); list() })))
  const won = t => { const d = pref('endings', []); if (!d.includes(g.i)) setPref('endings', [...d, g.i]); g.over = true; say(t, 'g', g.i + 1 < ENDINGS.length ? btn('Next Endgame', () => pick(g.i + 1), true) : null) }
  const over = () => { const f = X.fen(), men = readFEN(f).filter(Boolean).length, mated = !X.legal.length && X.n().k, draw = !X.legal.length || men === 2 || +f.split(' ')[4] >= 100; if (mated) { if (!you()) won('Checkmate. Well done!'); else { g.over = true; say('Checkmate. Try it again.', 'r') } return true } if (draw || !g.goal && g.moves >= 25) { if (g.goal) { g.over = true; say('It ended in a draw. Try it again.', 'r') } else won('You held the draw. Well done!'); return true } return false }
  const undo = async () => { for (let i = 0; i < 2 && X.node; i++) { const p = X.n().p; await X.edit('delete'); if (X.node !== p) await X.go(p, true); if (you()) break } g.over = false; say() }
  async function mine_(m) {
    if (!g || g.over || busyNow || !you()) { X.B.redraw(); return true } busyNow = true
    try {
      await X.play(m.u); g.moves++; if (over()) return true; const t = await X.tables(X.fen()), now = val(t); let u
      if (t.moves?.length) { const s = l => l.sort((a, c) => c.result - a.result || (a.result > 0 ? a.distance - c.distance : c.distance - a.distance))[0]; u = s([...t.moves]).u } else { const v = await judgeOne(X.fen()); u = v?.move }   // no tables at hand: the engine defends
      if (now != null && now < g.goal) { g.over = true; say(`${fig(m.s)} lets ${g.goal ? 'the win' : 'the draw'} slip.`, 'r', btn('Take It Back', undo, true)); return true }
      if (u) { await wait(300); if (g) await X.play(u) } if (g && !over()) say(null, null, btn('Hint', async () => { const q = await X.tables(X.fen()), z = q.moves?.length ? [...q.moves].sort((a, c) => c.result - a.result || (a.result > 0 ? a.distance - c.distance : 0))[0].u : (await judgeOne(X.fen()))?.move; if (z) X.B.set({ best: arrowOf(z) }, false) }))
    } finally { busyNow = false } return true
  }
  const leave = () => { g = null; X.match = null; X.onMove = null; X.think() }
  return { update(w) { if (w === 'game' && !g) list() }, close: leave }
}

// ——— Puzzles from your own games, and progress over time
const Puzzles = async (_, main) => {
  let all = (await A.coach()).puzzles || {}, q, p, tried, good = 0; const b = page(main); reportChrome('My Puzzles')
  const B = Board({ move: (x, y) => attempt(() => answer(x, y)), draw() { } }), msg = h('div', { role: 'status', style: 'min-height:56px;font-size:16px' }), acts = h('div.bar'), count = h('p.dim'), head = h('h1'), sub = h('p')
  const say = (s, k) => msg.replaceChildren(h('b', { style: k ? `color:${HUE[k]}` : '' }, fig(s)))
  const mark = ok => { if (tried) return; tried = true; if (ok) good++; p.box = ok ? p.box + 1 : 0; p.due = Date.now() + (ok ? DAYS[p.box] || 0 : 0) * 864e5; const { id, ...rest } = p; A.coach({ answer: true, puzzles: { [id]: rest } }) }
  function home(done) { const l = Object.values(all), due = l.filter(isDue).length, solid = l.filter(x => x.box >= DAYS.length).length; b.replaceChildren(l.length ? h('div', h('h1', done ? `${good} right the first time` : 'Puzzles from your games'), h('p.dim', 'Each mistake from a reviewed game comes back after 1, 3, 7 and 16 days, until you have solved it five times in a row.'), facts([['Puzzles', num(l.length)], ['Due now', num(due)], ['Solved for good', num(solid)]]), btn(due ? `Solve ${due}` : 'Nothing Due Today', () => due && begin(), true)) : empty('target', 'No puzzles yet', 'Review one of your own games. The moves you got wrong turn into puzzles here.')) }
  function begin() { q = Object.entries(all).filter(([, x]) => isDue(x)).map(([id, x]) => ({ id, ...x })); good = 0; b.replaceChildren(h('div', { style: 'display:flex;gap:24px;height:100%' }, h('div', { style: 'position:relative;flex:1.4;min-width:300px;min-height:420px' }, B.el), h('div.grow', head, sub, msg, acts, count))); return next() }
  async function next() { if (!q.length) { all = (await A.coach()).puzzles; return home(true) } p = q.shift(); tried = false; B.locked = false; const w = p.fen.split(' ')[1] === 'w'; if (B.flipped === w) B.flip(!w); head.textContent = `${w ? 'White' : 'Black'} to move`; sub.replaceChildren(`You played ${fig(p.played)} here. Find something better.`, h('br'), h('span.dim.small', p.from)); say(''); count.textContent = `${q.length} more`; acts.replaceChildren(btn('Show the Best Move', show), btn('Stop', () => home())); B.set({ fen: p.fen, best: [], last: null }, true); B.legal = await core('legal', { fen: p.fen }) }
  const finish = () => { B.locked = true; acts.replaceChildren(btn(q.length ? 'Next' : 'Finish', next, true)); acts.firstChild.focus() }
  function show() { mark(false); const m = B.legal.find(x => x.u === p.best); say(`The best move is ${m?.s || p.best}.`); B.set({ best: arrowOf(p.best) }, false); finish() }
  async function answer(x, y) { const l = B.legal.filter(m => m.m[0] === x && m.m[1] === y); if (!l.length || B.locked) return; const m = l.find(k => k.u === p.best) || l[0]; B.locked = true; const ok = await goodTry(p.fen, m, p.best, p.chance); B.locked = false; if (!ok) { mark(false); B.redraw(); return say(`${m.s} is not it. Try again.`, 'r') } mark(true); const r = await core('line', { fen: p.fen, moves: [m.u] }); B.set({ fen: r.fen, last: [x, y], best: [] }, true); say(`Yes, ${m.s}!`, 'g'); finish() }
  home()
}
/** What the numbers say, in words. games: oldest first. */
function habitsOf(games) {
  const mean = l => { l = l.filter(v => v != null); return l.length ? l.reduce((a, c) => a + c) / l.length : null }, ph = ['the opening', 'the middlegame', 'endgames'].map((n, i) => [n, mean(games.map(g => g.phases[i])), games.filter(g => g.phases[i] != null).length]).filter(p => p[1] != null && p[2] >= Math.min(3, games.length)), out = []
  if (ph.length > 1) { const s = [...ph].sort((a, c) => a[1] - c[1]); out.push(`You lose most points in ${s[0][0]}: ${s[0][1].toFixed(0)} accuracy, against ${s.at(-1)[1].toFixed(0)} in ${s.at(-1)[0]}.`) }
  HABITS.map(([, , t], i) => [t, games.reduce((a, g) => a + (g.habits?.[i] || 0), 0)]).filter(x => x[1]).sort((a, c) => c[1] - a[1]).slice(0, 2).forEach(([t, n]) => out.push(`${t[0].toUpperCase() + t.slice(1)}: ${n} in ${games.length} ${games.length === 1 ? 'game' : 'games'}.`))
  const side = [0, 1].map(s => mean(games.filter(g => g.side === s).map(g => g.accuracy))); if (side[0] != null && side[1] != null && Math.abs(side[0] - side[1]) >= 3) out.push(`You play better with ${side[0] > side[1] ? 'White' : 'Black'}.`)
  if (games.length >= 10) { const a = mean(games.slice(-5).map(g => g.accuracy)), c = mean(games.slice(0, -5).map(g => g.accuracy)); if (Math.abs(a - c) >= 2) out.push(a > c ? `Your last five games were more accurate than before, ${a.toFixed(0)} against ${c.toFixed(0)}.` : `Your last five games were less accurate than before, ${a.toFixed(0)} against ${c.toFixed(0)}.`) }
  return out
}
const Progress = async (_, main) => {
  const b = page(main), l = Object.values((await A.coach()).games || {}).sort((a, c) => (a.date || '').localeCompare(c.date || '') || a.at - c.at); reportChrome('My Progress')
  if (!l.length) return b.replaceChildren(empty('chart', 'No reviewed games yet', 'Review your own games and your accuracy, rating and habits show up here.'))
  const mean = v => { v = v.filter(x => x != null); return v.length ? v.reduce((a, c) => a + c) / v.length : null }, fmt = (v, n = 0) => v == null ? '–' : v.toFixed(n)
  const chart = (title, k, lo, hi, c) => { const v = l.map(g => g[k]); if (v.filter(x => x != null).length < 2) return null; const W = 640, H = 130, X = i => i / (l.length - 1) * W, Y = x => H - (x - lo) / (hi - lo) * H, say = h('span.dim.small', ''), tell = i => say.textContent = v[i] == null ? '' : `${k === 'accuracy' ? v[i].toFixed(1) : v[i]}  ·  ${l[i].white} – ${l[i].black}  ${(l[i].date || '').replace(/\.\?\?/g, '')}`; tell(v.length - 1)
    return h('div', h('div.bar', h('h2', { style: 'margin:22px 0 8px' }, title), say), h('div', { style: 'display:flex;gap:8px' }, h('div.dim.small', { style: `width:30px;display:flex;flex-direction:column;justify-content:space-between;height:${H}px;text-align:right` }, h('span', hi), h('span', lo)), h('div', { style: `flex:1;height:${H}px;border-block:1px solid var(--line)`, onmousemove: e => { const r = e.currentTarget.getBoundingClientRect(); tell(clamp(Math.round((e.clientX - r.left) / r.width * (l.length - 1)), 0, l.length - 1)) }, html: `<svg viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" style="width:100%;height:100%;display:block;overflow:visible" role="img" aria-label="${title} by game"><polyline points="${v.map((x, i) => x == null ? '' : X(i).toFixed(1) + ',' + Y(x).toFixed(1)).join(' ')}" fill="none" stroke="${c}" stroke-width="2.5" stroke-linejoin="round" vector-effect="non-scaling-stroke"/></svg>` }))) }
  const rate = l.map(g => g.rating).filter(Boolean), lo = Math.floor(Math.min(...rate, 3000) / 200) * 200, hi = Math.ceil((Math.max(...rate, 100) + 1) / 200) * 200, ph = ['Opening', 'Middlegame', 'Endgame'].map((n, i) => [n, mean(l.map(g => g.phases[i]))])
  b.replaceChildren(h('h1', 'My progress'), facts([['Reviewed games', num(l.length)], ['Accuracy', fmt(mean(l.map(g => g.accuracy)), 1)], ['Game Rating', fmt(mean(rate))], ['Blunders a game', fmt(mean(l.map(g => g.kinds[8])), 1)]]), h('ul', { style: 'line-height:1.8;font-size:15px;padding-left:20px' }, habitsOf(l).map(s => h('li', s))), chart('Accuracy', 'accuracy', 0, 100, HUE.g), chart('Game Rating', 'rating', lo, hi, HUE.b),
    h('h2', 'Accuracy by phase'), ...ph.map(([n, v]) => v == null ? null : h('div', { style: 'display:grid;grid-template-columns:100px 1fr 40px;gap:10px;align-items:center;margin:7px 0' }, h('span', n), h('div', { style: 'height:10px;border-radius:5px;background:var(--line);overflow:hidden' }, h('i', { style: `display:block;height:100%;border-radius:5px;width:${v}%;background:${HUE.g}` })), h('b', fmt(v)))))
}

// ——— Games online: fetch, and only what is new for a database that is already here
const ONLINE = /^(.+) \((Lichess|Chess\.com)\)$/
const gamesIn = s => s.split(/\n(?=\[Event )/).filter(g => /^\s*\[Event /.test(g))
const gameKey = g => { const t = k => (g.match(new RegExp(`\\[${k} "([^"]*)"`))?.[1] || '').toLowerCase().replace(/[^\p{L}\d]/gu, ''); let m = g.replace(/^\s*\[.*\]\s*$/gm, '').replace(/\{[^}]*\}/g, ''), n; while ((n = m.replace(/\([^()]*\)/g, '')) !== m) m = n; return t('White') + '|' + t('Black') + '|' + m.replace(/\$\d+|\d+\.+|1-0|0-1|1\/2-1\/2|[*+#!?=\s]/g, '') }
async function fetchGames(who, site, max, since = 0) {
  if (site === 'Lichess') return A.fetch('https://lichess.org/api/games/user/' + encodeURIComponent(who), { max, clocks: true, opening: true, ...since ? { since } : {} })
  const l = JSON.parse(await A.fetch(`https://api.chess.com/pub/player/${encodeURIComponent(who.toLowerCase())}/games/archives`)).archives.reverse(); let k = 0, pgn = ''
  for (const u of l) { const [y, m] = u.split('/').slice(-2); if (since && Date.UTC(+y, +m, 1) < since) break; const g = JSON.parse(await A.fetch(u)).games.reverse().filter(x => x.pgn && x.end_time * 1000 >= since).map(x => x.pgn); pgn += g.slice(0, max - k).join('\n\n') + '\n\n'; if ((k += g.length) >= max) break } return pgn
}
/** Adds the games that are not in the database yet. Two days are looked at twice, and the moves tell what is already there. */
async function updateOnline(d) {
  const [, who, site] = d.name.match(ONLINE), old = await A.readPGN(d.path), days = [...old.matchAll(/\[(?:UTC)?Date "(\d{4})\.(\d\d)\.(\d\d)"/g)].map(m => Date.UTC(m[1], m[2] - 1, m[3])).reduce((a, c) => Math.max(a, c), 0), have = new Set(gamesIn(old).map(gameKey))
  const l = gamesIn(await fetchGames(who, site, days ? 5000 : 500, days ? days - 1728e5 : 0)).filter(g => !have.has(gameKey(g))); if (l.length) await core('addPGN', { db: d.path, pgn: l.join('\n\n') }); return l.length
}
let syncing = false; async function syncOnline() { if (syncing) return; syncing = true; try { const f = pref('follow', []); for (const d of await A.databases()) if (f.includes(d.path) && ONLINE.test(d.name)) try { const n = await updateOnline(d); if (n) toast(`${n} new ${n === 1 ? 'game' : 'games'} in ${d.name}.`) } catch (e) { console.warn(e.message) } } finally { syncing = false } }
const setFollow = (p, on) => setPref('follow', [...pref('follow', []).filter(x => x !== p), ...on ? [p] : []])
async function onlineGames(name = pref('onlineName', ''), site = pref('onlineSite', 'Lichess')) {
  const all = (await A.databases()).filter(d => ONLINE.test(d.name)), n = h('input', { value: name, placeholder: 'Player name', oninput: () => look() }), s = select(['Lichess', 'Chess.com'], site, () => look()), c = select([['100', 'The last 100 games'], ['500', 'The last 500 games'], ['2000', 'The last 2,000 games']], '500')
  const here = () => all.find(d => d.name.toLowerCase() === `${n.value.trim()} (${s.value})`.toLowerCase()), many = field('How many', c), auto = box('Check for new games regularly and add them', false), me = box('These are my games', !pref('myNames', []).length || mine(name)), note = h('p.dim')
  const say = k => k ? `${k} new ${k === 1 ? 'game' : 'games'} added.` : 'Already up to date.', rows = all.map(d => h('div.bar', { style: 'margin:6px 0' }, h('b.grow', d.name), box('Regularly', pref('follow', []).includes(d.path), v => setFollow(d.path, v)), btn('Update', async () => { toast('Looking for new games…'); toast(say(await updateOnline(d))) })))
  const look = () => { const d = here(), go = $('dialog[open] .btn.go'); many.hidden = !!d; auto.input.checked = !!d && pref('follow', []).includes(d.path); note.textContent = d ? 'You already have these games. Only the new ones are added.' : 'Gets the public games of any player. No sign-in is needed.'; if (go) go.textContent = d ? 'Update Database' : 'Get Games' }
  const answer = dialog('Online Games', [rows.length ? h('div', h('h2', 'Your databases'), rows, h('h2', 'Get games')) : null, note, field('Website', s), field('Name', n), many, h('div', { style: 'margin:8px 0' }, me), h('div', { style: 'margin:8px 0' }, auto)].filter(Boolean), [['Cancel', false], ['Get Games', () => n.value.trim() ? true : false, true]]); look(); if (!await answer) return
  const who = n.value.trim(), d = here(); setPref('onlineName', who); setPref('onlineSite', s.value); if (me.input.checked) addName(who)
  if (d) { setFollow(d.path, auto.input.checked); toast('Looking for new games…'); toast(say(await updateOnline(d))); return A.openWindow('list', { db: d.path }) }
  toast('Getting the games…'); const pgn = await fetchGames(who, s.value, +c.value); if (!pgn.trim()) throw new Error('This player has no public games.')
  const db = await A.newDatabase(`${who} (${s.value})`); await core('addPGN', { db, pgn }); setFollow(db, auto.input.checked); A.openWindow('list', { db })
}

// ——— Simple mode: four things, and everything else one click away
const report = what => A.openWindow('report', { what }), onBoard = f => A.openWindow('board', f), here = () => window.X?.ready
const levelItems = () => Object.keys(LEVELS).map(l => ({ t: `Play someone around ${l}`, i: 'user', f: () => onBoard({ panel: 'Play', level: +l }) }))
const SIMPLE = [
  { t: 'Play', i: 'pc', c: 'g', d: 'Pick an opponent, then see how you did', m: () => [...levelItems(), null, { t: 'Endgame practice', i: 'target', f: () => onBoard({ panel: 'Endgames' }) }, { t: 'Puzzles from my games', i: 'star', f: () => report('puzzles') }] },
  { t: 'Review', i: 'star', c: 'y', d: 'Go through a game with the coach', m: () => [here() && { t: 'This game', i: 'star', f: () => X.reviewGame() }, pref('lastGame') && { t: 'My last game', i: 'redo', f: () => onBoard({ ...pref('lastGame'), review: true }) }, { t: 'Paste a game', i: 'paste', f: async () => { const pgn = (await A.paste()).trim(); if (!pgn) throw new Error('Copy a game first, then choose this.'); await onBoard({ pgn, review: true }) } }, { t: 'Get my online games…', i: 'globe', f: () => onlineGames() }, null, { t: 'My progress', i: 'chart', f: () => report('progress') }].filter(x => x !== false && x !== undefined) },
  { t: 'Openings', i: 'book', c: 'o', d: 'See what is played and train your lines', m: () => [{ t: 'Explore openings', i: 'book', f: () => here() ? X.show('Openings Book') : onBoard({ panel: 'Openings Book' }) }, { t: 'My lines with White', i: 'target', f: () => A.openWindow('report', { what: 'repertoire', black: false }) }, { t: 'My lines with Black', i: 'target', f: () => A.openWindow('report', { what: 'repertoire', black: true }) }, { t: 'Ready-made repertoires', i: 'star', f: () => A.openWindow('report', { what: 'ready' }) }] },
  { t: 'My Games', i: 'db', c: 'b', d: 'Every game you have kept', f: async () => A.openWindow('list', { db: await A.myGames() }) }]
const runSimple = q => e => { if (q.f) return attempt(q.f); const r = e.currentTarget.getBoundingClientRect(); menu(r.left, r.bottom + 4, q.m()) }
const omni = () => h('button.omni', { onclick: () => palette(), title: 'Search for any command' }, icon('search'), h('span', 'Search (Ctrl + K)'))
const simpleBar = () => h('div.simple', SIMPLE.map(q => h('button', { onclick: runSimple(q) }, icon(q.i, HUE[q.c]), q.t)), h('span.grow'), omni(), h('button', { onclick: () => tour(), title: 'See the welcome tour again' }, icon('info'), 'Tour'), h('button', { onclick: () => setSimple(false) }, icon('more'), 'All Tools'))
const simpleHome = () => h('div.home', h('h1', 'What would you like to do?'), h('div', SIMPLE.map(q => h('button', { onclick: runSimple(q) }, icon(q.i, HUE[q.c]), h('b', q.t), h('span.dim', q.d)))))
const setSimple = v => { setPref('simple', v); rechrome(); dispatchEvent(new Event('simple')) }
on('settings', s => { if (ribbonState.args && !!s.simple !== !!ribbonState.simple) { rechrome(); dispatchEvent(new Event('simple')) } })

// ——— Search for any command
function palette() {
  if ($('dialog[open]')) return; const [, quick, file, tabs] = ribbonState.args || [], seen = new Set(), all = []
  const add = (q, w) => { if (!q || q.on === false || !q.t) return; if (q.m) { let l = []; try { l = typeof q.m === 'function' ? q.m() : q.m } catch { } return l.forEach(k => add(k, q.t)) } const id = w + q.t.toLowerCase(); if (!q.f || seen.has(id)) return; seen.add(id); all.push({ ...q, w }) }
  SIMPLE.forEach(q => q.m ? q.m().forEach(k => add(k, q.t)) : add(q, '')); for (const t in tabs || {}) for (const [g, l] of tabs[t]()) l.forEach(q => add(q, g)); file?.().forEach(q => add(q, 'File')); quick?.forEach(q => add(q, ''))
  add({ t: pref('simple') ? 'Show all tools' : 'Simple mode', i: 'more', f: () => setSimple(!pref('simple')) }, 'View'); let l = all, at = 0
  const inp = h('input', { placeholder: 'Type what you want to do', role: 'combobox', 'aria-expanded': 'true', 'aria-controls': 'pal', oninput: () => { const w = inp.value.toLowerCase().split(/\s+/).filter(Boolean); l = all.filter(q => w.every(k => (q.t + ' ' + q.w).toLowerCase().includes(k))).sort((a, c) => c.t.toLowerCase().startsWith(w[0] || '') - a.t.toLowerCase().startsWith(w[0] || '')); at = 0; draw() } }), out = h('div.pal', { id: 'pal', role: 'listbox' }), d = h('dialog.palette', inp, out)
  const close = () => { d.close(); d.remove() }, go = q => { close(); if (q) attempt(q.f) }
  const draw = () => { out.replaceChildren(...l.length ? l.map((q, i) => h('button', { type: 'button', role: 'option', id: 'pal' + i, 'aria-selected': String(i === at), tabIndex: -1, className: i === at ? 'on' : '', onclick: () => go(q) }, icon(q.i || 'right', HUE[q.c || 'b']), h('span.grow', q.t), h('span.dim.small', q.w))) : [h('p.dim', { style: 'padding:12px' }, 'No command with this name.')]); inp.setAttribute('aria-activedescendant', 'pal' + at); $('.on', out)?.scrollIntoView({ block: 'nearest' }) }
  d.addEventListener('keydown', e => { if (e.key === 'ArrowDown') at = Math.min(l.length - 1, at + 1); else if (e.key === 'ArrowUp') at = Math.max(0, at - 1); else if (e.key === 'Enter') { e.preventDefault(); return go(l[at]) } else return; e.preventDefault(); draw() })
  d.addEventListener('cancel', e => { e.preventDefault(); close() }); d.addEventListener('pointerdown', e => { if (e.target === d) close() }); document.body.append(d); d.showModal(); draw(); inp.focus()
}
addEventListener('keydown', e => { if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); e.stopPropagation(); palette() } }, true)

// ——— The guided tour: a cursor goes round the real window, clicks things and says what they are for. One for each view, and again whenever it is asked for
const SAMPLE = '[Event "Paris"]\n[White "Morphy, Paul"]\n[Black "Duke Karl"]\n[Date "1858.??.??"]\n[Result "1-0"]\n\n1. e4 e5 2. Nf3 d6 3. d4 Bg4 4. dxe5 Bxf3 5. Qxf3 dxe5 6. Bc4 Nf6 7. Qb3 Qe7 8. Nc3 c6 9. Bg5 b5 10. Nxb5 cxb5 11. Bxb5+ Nbd7 12. O-O-O Rd8 13. Rxd7 Rxd7 14. Rd1 Qe6 15. Bxd7+ Nxd7 16. Qb8+ Nxb8 17. Rd8# 1-0'
const byText = (sel, t) => () => [...document.querySelectorAll(sel)].find(b => b.textContent.replace(' ▾', '') === t && b.getClientRects().length), press = el => el.click()
const ribbonTab = t => ({ at: byText('.tabs button', t), click: el => { ribbonState.fold = false; if (ribbonState.tab !== t) el.click() } }), tool = t => byText('.ribbon button', t), four = t => byText('.simple button', t)
const onTab = t => () => { if (ribbonState.tab !== t || ribbonState.fold) { ribbonState.tab = t; ribbonState.fold = false; rechrome() } }
const TOURS = {
  home: {
    advanced: () => [
      { at: () => $('.bases'), t: 'Your library', s: 'Every database is an icon here. Double-click one to see its games.' },
      { ...ribbonTab('Home'), t: 'The ribbon', s: 'All the tools are up here, sorted into tabs. Click a tab again to fold the ribbon away.' },
      { before: onTab('Home'), at: tool('Online Games'), t: 'Bring your games', s: 'Enter your name on Lichess or Chess.com and your games come in. New ones can be added by themselves.' },
      { before: onTab('Home'), at: tool('My Puzzles'), t: 'Learn from your mistakes', s: 'Mistakes from your reviewed games become puzzles. They come back until you solve them every time.' },
      { before: onTab('Home'), at: tool('White Repertoire'), t: 'Your openings', s: 'Keep the lines you want to know here, one collection for each colour, and train them.' },
      { before: onTab('Home'), at: tool('Engine Management'), t: 'The engine', s: 'It plays against you and does the coach’s analysis. If you have none yet, get a free one here.' },
      { at: () => $('.omni'), t: 'Find anything', s: 'Press Ctrl K and type what you want to do.' },
      { at: byText('.tabs button', 'Simple'), t: 'Fewer buttons', s: 'This changes to the simple view, with four things to choose from. You can change back whenever you like.' }],
    simple: () => [
      { at: four('Play'), click: press, t: 'Play', s: 'Play someone around 800, 1200 or 1600, practice endgames, or solve puzzles from your own games.' },
      { at: four('Review'), click: press, t: 'Review', s: 'The coach goes through a game with you. Get your games from Lichess or Chess.com here too.' },
      { at: four('Openings'), click: press, t: 'Openings', s: 'See what is played in any position, and keep the lines you want to know.' },
      { at: four('My Games'), t: 'My Games', s: 'Every game you save is kept here.' },
      { at: () => $('.omni'), t: 'Find anything', s: 'Press Ctrl K and type what you want to do.' },
      { at: four('All Tools'), t: 'When you want more', s: 'One click shows the full ribbon, and Simple brings you back here.' }]
  },
  board: {
    advanced: () => [
      { at: () => B0(), click: () => X.go(X.st.main.filter(i => i)[4] ?? 0), t: 'The board', s: 'Drag a piece to move it. The arrow keys go through the game.' },
      { before: () => X.show('Notation'), at: () => $('.sym')?.parentElement, t: 'The moves', s: 'Click a move to go to it. Play something else and it is kept as a variation.' },
      { at: byText('.pills button', 'Openings Book'), click: () => X.show('Openings Book'), t: 'Openings Book', s: 'What is played in this position, how often, and how well it does.' },
      { ...ribbonTab('Analysis'), t: 'Analysis', s: 'Everything the engine can tell you about a game is on this tab.' },
      { before: onTab('Analysis'), at: tool('Game Review'), t: 'Game Review', s: 'The coach explains the game, and stops at each mistake so that you can look for the better move.' },
      { before: onTab('Training'), at: tool('Play the Engine'), click: press, t: 'Play', s: 'Choose an opponent of about your strength, then go straight into the review.' },
      { before: onTab('Home'), at: tool('Default Engine'), t: 'Live analysis', s: 'Turn this on and the engine shows its best lines while you look around.' },
      { at: byText('.tabs button', 'File'), t: 'That is the tour', s: 'Save and export are in here. So is the Welcome Tour, for whenever you want to see this again.' }],
    simple: () => [
      { at: () => B0(), click: () => X.go(X.st.main.filter(i => i)[4] ?? 0), t: 'The board', s: 'Drag a piece to move it. The arrow keys go through the game.' },
      { before: () => X.show('Notation'), at: () => $('.sym')?.parentElement, t: 'The moves', s: 'Click a move to go to it.' },
      { at: four('Review'), click: press, t: 'Review this game', s: 'The coach explains the game, and stops at each mistake so that you can look for the better move.' },
      { at: four('Tour'), t: 'That is the tour', s: 'Click here whenever you want to see it again.' }]
  }
}
const B0 = () => X.B.el
function guide(steps, last) {
  $('.tourlay')?.remove(); const calm = matchMedia('(prefers-reduced-motion:reduce)').matches, W = innerWidth, cur = h('div.cur'), ring = h('div.ring'), say = h('div.tourtip', { role: 'dialog', 'aria-label': 'Tour' }), g = h('div.tourlay', ring, cur, say); let at = 0, turn = 0
  cur.innerHTML = '<svg viewBox="0 0 24 24" width="30" height="30"><path d="M5 2.5v17l4.6-4.3 3 6.6 3-1.4-3-6.4h6.6z" fill="#111" stroke="#fff" stroke-width="1.6" stroke-linejoin="round"/></svg>'
  cur.style.transform = `translate(${W / 2}px,${innerHeight / 2}px)`; const shut = () => document.querySelectorAll('.menu').forEach(m => m.remove())
  const end = () => { turn++; shut(); g.remove(); removeEventListener('keydown', key, true); removeEventListener('resize', again) }
  const go = async (i, dir = 1) => {
    if (i >= steps.length) { end(); return last?.f() } const my = ++turn, s = steps[at = i]; shut(); say.classList.remove('on'); ring.classList.remove('on'); await s.before?.(); if (my !== turn) return
    const el = s.at(); if (!el) return i + dir < 0 ? null : go(i + dir, dir); el.scrollIntoView({ block: 'nearest', inline: 'nearest' }); const r = el.getBoundingClientRect(), big = r.height > 160, x = r.left + r.width / 2, y = big ? r.top + r.height * .45 : r.top + r.height * .6
    cur.style.transform = `translate(${x}px,${y}px)`; if (!calm) await new Promise(f => setTimeout(f, 620)); if (my !== turn) return
    if (s.click) { cur.classList.remove('hit'); void cur.offsetWidth; cur.classList.add('hit'); await attempt(() => s.click(s.at() || el)); if (my !== turn) return }
    const now = (s.at() || el).getBoundingClientRect(), m = $('.menu')?.getBoundingClientRect(); Object.assign(ring.style, { left: now.left - 4 + 'px', top: now.top - 4 + 'px', width: now.width + 8 + 'px', height: now.height + 8 + 'px' }); ring.classList.add('on')
    const fin = i === steps.length - 1; say.replaceChildren(h('b', s.t), h('p', { 'aria-live': 'polite' }, s.s), h('div.end', h('span.dim.small', `${i + 1} of ${steps.length}`), h('span.grow'), !fin || last ? h('button.skip', { onclick: end }, 'Skip') : '', i ? btn('Back', () => go(i - 1, -1)) : '', btn(fin ? last?.t || 'Done' : 'Next', () => go(i + 1), true)))
    const w = say.offsetWidth, t = say.offsetHeight, above = y - t - 18; let left = Math.max(12, Math.min(W - w - 12, x - 40)), top = above > 8 ? above : y + 40; if (m && top + t > m.top && top < m.bottom && left < m.right && left + w > m.left) left = m.right + 12 + w < W ? m.right + 12 : m.left - w - 12
    Object.assign(say.style, { left: left + 'px', top: top + 'px', transformOrigin: `${x - left}px ${above > 8 ? t : 0}px` }); say.classList.add('on'); say.querySelector('.end').lastChild.focus({ focusVisible: false })
  }
  const again = () => go(at), key = e => { if (!g.isConnected) return; const k = e.key; if (k === 'Tab' || k === 'Enter' || k === ' ') return e.stopPropagation(); e.stopPropagation(); e.preventDefault(); if (k === 'Escape') end(); else if (k === 'ArrowRight') go(at + 1); else if (k === 'ArrowLeft' && at) go(at - 1, -1) }
  g.addEventListener('pointerdown', e => e.stopPropagation()); addEventListener('keydown', key, true); addEventListener('resize', again); document.body.append(g); go(0)
}
const boardTour = () => guide(TOURS.board[pref('simple', false) ? 'simple' : 'advanced']())
function tour() {   // first the choice of view, with everything shown unless the reader chooses otherwise
  if ($('dialog[open]')) return; const d = h('dialog.tour'), close = () => { setPref('toured', true); d.close(); d.remove() }
  const start = simple => { close(); if (!!pref('simple', false) !== simple) setSimple(simple); if (here()) return boardTour(); guide(TOURS.home[simple ? 'simple' : 'advanced'](), { t: 'Show Me the Board', f: () => onBoard({ pgn: SAMPLE, tour: true }) }) }
  const card = (t, s, i, c, v) => h('button', { onclick: () => start(v), 'aria-label': `${t}. ${s}` }, h('div.art2', { style: `--k:${HUE[c]}` }, icon(i)), h('b', t), h('span.dim', s))
  d.append(h('h1', 'Welcome to ChessAic Reader'), h('p', 'Choose how it should look, and take a short tour. You can change this at any time.'), h('div.pick', card('Advanced', 'Every tool, in a ribbon', 'board', 'b', false), card('Simple', 'Four buttons, and the rest one click away', 'star', 'g', true)), h('div.end', btn('Skip the Tour', close)))
  d.addEventListener('cancel', e => { e.preventDefault(); close() }); document.body.append(d); d.showModal(); d.querySelector('.pick button').focus({ focusVisible: false })
}
const Ready = async (_, main) => {
  const b = page(main), sets = new Map(), tag = (g, k) => g.match(new RegExp(`\\[${k} "([^"]*)"`))?.[1] || ''; reportChrome('Ready-Made Repertoires')
  for (const g of gamesIn(await A.readyMade())) { const k = tag(g, 'Event') + tag(g, 'Source'); if (!sets.has(k)) sets.set(k, { name: tag(g, 'Event'), about: tag(g, 'Annotator'), black: tag(g, 'Source') === 'Black', games: [] }); sets.get(k).games.push(g) }
  const file = s => `${s.name.replace(/:/g, ',')} (${s.black ? 'Black' : 'White'})`, draw = async () => {
    const have = new Map((await A.databases()).map(d => [d.name, d.path]))
    const card = s => { const p = have.get(file(s)), pgn = s.games.join('\n'); return h('div.card.ready', h('b', s.name), h('p.dim', s.about), h('span.dim.small', `${s.games.length} ${s.games.length === 1 ? 'chapter' : 'chapters'}`), h('div.bar',
      p ? btn('Open', () => A.openWindow('list', { db: p }), true) : btn('Get', () => attempt(async () => { const db = await A.newDatabase(file(s)); await core('addPGN', { db, pgn }); toast('Added to your databases, to edit as you like.'); await draw() }), true),
      btn('Add to My Lines', () => attempt(async () => { await core('repertoireAdd', { db: await A.repertoire(s.black), black: s.black, pgn }); toast(`Added to your ${s.black ? 'Black' : 'White'} repertoire.`) })))) }
    b.replaceChildren(h('h1', 'Ready-Made Repertoires'), h('p.dim', 'Lines that masters play. Get one as a database to edit, or add it to the lines you train.'), ...[false, true].flatMap(c => [h('h2', c ? 'With Black' : 'With White'), h('div.readies', [...sets.values()].filter(s => s.black === c).map(card))]))
  }
  await draw()
}
Object.assign(REPORTS, { puzzles: Puzzles, progress: Progress, ready: Ready })
boot()

// The board. Squares are numbered file * 8 + rank, as in the core.
const THEMES = { Wood: ['#e6c795', '#a5683c'], Blue: ['#dee5ec', '#7f9bb8'], Walnut: ['#f0dcbc', '#b1845c'], Green: ['#eceed8', '#779a5b'], Grey: ['#e2e2e4', '#9a9ca3'], Ivory: ['#f6eedd', '#cfae83'] }
const sqName = s => 'abcdefgh'[s >> 3] + ((s & 7) + 1), sqOf = n => (n.charCodeAt(0) - 97) * 8 + (+n[1] - 1)
const ARROW = { 2: '#1f9d55', 3: '#d9a400', 4: '#cc3b31', g: '#1f9d55', y: '#d9a400', r: '#cc3b31', b: '#2d6cdf' }
function readFEN(f) { const a = Array(64).fill(0); let r = 7, c = 0; for (const ch of f.split(' ')[0]) { if (ch === '/') { r--; c = 0 } else if (ch > '0' && ch < '9') c += +ch; else { a[c * 8 + r] = ' kqnbrp'.indexOf(ch.toLowerCase()) + (ch === ch.toLowerCase() ? 8 : 0); c++ } } return a }
let woodURL
function wood(hex) {   // long wavy growth rings with fine pores
  const c = document.createElement('canvas'), n = c.width = c.height = 256, x = c.getContext('2d'), d = x.createImageData(n, n), [r, g, b] = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16)), pore = Array.from({ length: n }, (_, i) => (Math.sin(i * 127.1) * 43758.5 % 1) / 2)
  for (let y = 0; y < n; y++) for (let i = 0; i < n; i++) { const u = i / n * 2 * Math.PI, v = y / n * 2 * Math.PI, k = 1 + .075 * Math.sin(v * 9 + 1.6 * Math.sin(u) + .7 * Math.sin(u * 2 + v * 2)) + .035 * Math.sin(v * 41 + 2.2 * Math.sin(u + 1)) + .07 * pore[(y + Math.round(2 * Math.sin(u * 2)) + n) % n], o = (y * n + i) * 4; d.data.set([r * k, g * k, b * k, 255], o) }
  x.putImageData(d, 0, 0); return `url(${c.toDataURL()})`
}
/** move(from, to) is asked for each move made on the board; draw(from, to, colour) for squares and arrows made with the right button. */
function Board({ move, draw, small, wheel }) {
  const brd = h('div.brd', { tabIndex: small ? -1 : 0, role: 'img', 'aria-label': 'Chess board' }), frame = h('div.frame', { style: 'width:100%;height:100%' }, brd), ns = 'http://www.w3.org/2000/svg', under = document.createElementNS(ns, 'svg'), over = document.createElementNS(ns, 'svg')
  for (const s of [under, over]) { s.setAttribute('class', 'art'); s.setAttribute('viewBox', '0 0 8 8'); s.style.cssText = 'inset:0;width:100%;height:100%' } over.style.zIndex = 4
  const B = { el: frame, flipped: false, fen: '', legal: [], marks: [], arrows: [], best: [], last: null, sel: -1, locked: false }
  let cells = Array(64).fill(0), nodes = new Map(), drag = null
  const xy = s => B.flipped ? [7 - (s >> 3), s & 7] : [s >> 3, 7 - (s & 7)], at = e => { const r = brd.getBoundingClientRect(), x = Math.floor((e.clientX - r.left) / r.width * 8), y = Math.floor((e.clientY - r.top) / r.height * 8); return x < 0 || y < 0 || x > 7 || y > 7 ? -1 : B.flipped ? (7 - x) * 8 + y : x * 8 + 7 - y }
  function layout() {
    const w = frame.clientWidth, hh = frame.clientHeight; if (!w || !hh) return
    const coords = !small && pref('coords', true), edge = small ? 0 : coords ? 24 : 10, bar = small ? 0 : 46, s = Math.floor((Math.min(w - 2 * edge - (small ? 0 : 8), hh - 2 * edge - bar)) / 8) * 8
    brd.style.width = brd.style.height = s + 'px'; brd.style.marginBottom = small ? 0 : '40px'
    const [l, d] = THEMES[pref('board', 'Blue')] || THEMES.Blue, isWood = pref('board') === 'Wood'
    if (!small) { frame.style.backgroundImage = woodURL ??= wood('#4a2f20'); brd.style.boxShadow = `0 0 0 ${edge}px #5a1f1c, 0 3px 16px ${edge}px #0007` }
    brd.style.background = `conic-gradient(${d} 25%, ${l} 0 50%, ${d} 0 75%, ${l} 0) 0 0 / 25% 25%`
    brd.querySelectorAll('.co').forEach(x => x.remove())
    if (coords) for (let i = 0; i < 8; i++) { const f = 'ABCDEFGH'[B.flipped ? 7 - i : i], r = B.flipped ? i + 1 : 8 - i, c = 'position:absolute;color:#f0dccb;font-weight:700;font-size:11.5px;display:grid;place-items:center;pointer-events:none;'; for (const k of [`top:-${edge}px`, `bottom:-${edge}px`]) brd.append(h('div.co', { style: c + `${k};left:${i * 12.5}%;width:12.5%;height:${edge}px` }, f)); for (const k of [`left:-${edge}px`, `right:-${edge}px`]) brd.append(h('div.co', { style: c + `${k};top:${i * 12.5}%;height:12.5%;width:${edge}px` }, String(r))) }
  }
  const place = (n, s, go) => { const [x, y] = xy(s); n.classList.toggle('mv', !!go); n.style.transform = `translate(${x * 100}%,${y * 100}%)` }
  function pieces(anim) {
    const now = readFEN(B.fen), style = pref('pieces', 'Classic'), gone = [], left = new Map()
    for (const [s, n] of nodes) if (now[s] !== n.p || n.style_ !== style) gone.push([s, n]); else left.set(s, n)
    for (let s = 0; s < 64; s++) if (now[s] && !left.has(s)) {
      const i = anim ? gone.findIndex(([, n]) => n.p === now[s] && n.style_ === style) : -1; let n
      if (i >= 0) { n = gone.splice(i, 1)[0][1]; place(n, s, true) } else { n = h('div.pc', { html: pieceSVG(now[s], style) }); n.p = now[s]; n.style_ = style; place(n, s); brd.insertBefore(n, over) }
      left.set(s, n)
    }
    gone.forEach(([, n]) => n.remove()); nodes = left; cells = now
  }
  function art() {
    const cell = (s, c, o) => { const [x, y] = xy(s); return `<rect x="${x}" y="${y}" width="1" height="1" fill="${c}" opacity="${o}"/>` }
    under.innerHTML = (B.last ? cell(B.last[0], '#f2c230', .4) + cell(B.last[1], '#f2c230', .5) : '') + B.marks.map(m => cell(m[1], ARROW[m[0]] || ARROW.g, .5)).join('') + (B.sel >= 0 ? cell(B.sel, '#2d6cdf', .45) + (pref('hints', true) ? B.legal.filter(m => m.m[0] === B.sel).map(m => { const [x, y] = xy(m.m[1]); return `<circle cx="${x + .5}" cy="${y + .5}" r="${cells[m.m[1]] ? .44 : .15}" fill="${cells[m.m[1]] ? 'none' : '#2d6cdf'}" stroke="#2d6cdf" stroke-width="${cells[m.m[1]] ? .07 : 0}" opacity=".6"/>` }).join('') : '') : '')
    const ar = (c, a, b, o, w = .17) => { const [x1, y1] = xy(a).map(v => v + .5), [x2, y2] = xy(b).map(v => v + .5), L = Math.hypot(x2 - x1, y2 - y1) || 1, ux = (x2 - x1) / L, uy = (y2 - y1) / L, q = w * 2.5, e = [x2 - ux * q * 1.1, y2 - uy * q * 1.1], t = [x2 + ux * .08, y2 + uy * .08], s = [x1 + ux * .25, y1 + uy * .25], nx = -uy, ny = ux, p = (o, k) => `${o[0] + nx * k},${o[1] + ny * k}`; return `<polygon points="${[p(s, w / 2), p(e, w / 2), p(e, q / 1.5), t.join(), p(e, -q / 1.5), p(e, -w / 2), p(s, -w / 2)].join(' ')}" fill="${c}" opacity="${o}"/>` }
    over.innerHTML = B.arrows.map(a => ar(ARROW[a[0]] || ARROW.g, a[1], a[2], .72)).join('') + B.best.map(a => ar(a[2] || ARROW.b, a[0], a[1], .8, .13)).join('')
  }
  B.set = (o, anim = true) => { const was = B.fen; Object.assign(B, o); if (o.fen !== undefined && o.fen !== was) B.sel = -1; pieces(anim && was && pref('animate', true)); art() }
  B.flip = v => { B.flipped = v ?? !B.flipped; layout(); nodes.forEach((n, s) => place(n, s)); art() }
  B.redraw = () => { layout(); pieces(false); art() }
  const try_ = (a, b) => { if (B.legal.some(m => m.m[0] === a && m.m[1] === b)) { B.sel = -1; move(a, b); return true } }
  if (!small) {
    brd.addEventListener('contextmenu', e => e.preventDefault())
    brd.addEventListener('pointerdown', e => {
      const s = at(e); if (s < 0 || B.locked) return
      if (e.button === 2) { drag = { right: s, c: e.altKey ? 4 : e.shiftKey ? 3 : 2 }; brd.setPointerCapture(e.pointerId); return }
      if (e.button) return
      if (B.sel >= 0 && B.sel !== s && try_(B.sel, s)) return
      if (cells[s] && B.legal.some(m => m.m[0] === s)) { const again = B.sel === s; B.sel = s; drag = { s, n: nodes.get(s), again, x: e.clientX, y: e.clientY }; brd.setPointerCapture(e.pointerId) } else {   // an empty square: the one move that leads there
        const l = B.legal.filter(m => m.m[1] === s); if (l.length === 1 && B.sel < 0 && pref('oneClick', false)) return void move(...l[0].m); B.sel = -1 } art()
    })
    brd.addEventListener('pointermove', e => { if (!drag?.n || (!drag.go && Math.hypot(e.clientX - drag.x, e.clientY - drag.y) < 4)) return; drag.go = true; const r = brd.getBoundingClientRect(), z = r.width / 8; drag.n.classList.add('drag'); drag.n.classList.remove('mv'); drag.n.style.transform = `translate(${e.clientX - r.left - z / 2}px,${e.clientY - r.top - z / 2}px)` })
    brd.addEventListener('pointerup', e => {
      const d = drag, s = at(e); drag = null; if (!d) return
      if (d.right !== undefined) { if (s >= 0) draw?.(d.right, s, d.c); return }
      d.n.classList.remove('drag'); if (!d.go) { if (d.again) { B.sel = -1; art() } return }
      if (s >= 0 && s !== d.s && B.legal.some(m => m.m[0] === d.s && m.m[1] === s)) { place(d.n, s); try_(d.s, s) } else { place(d.n, d.s, true); art() }
    })
    let sum = 0; frame.addEventListener('wheel', e => { sum += e.deltaY; if (Math.abs(sum) >= 60) { wheel?.(sum > 0 ? 1 : -1); sum = 0 } }, { passive: true })
  }
  brd.append(under, over); new ResizeObserver(layout).observe(frame); layout(); return B
}

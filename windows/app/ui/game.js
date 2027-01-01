// The board window: board, notation, engines, editing and saving.
const PIECE = { q: 2, r: 5, b: 4, n: 3 }, uciOf = m => sqName(m[0]) + sqName(m[1]) + (m[2] ? { 2: 'q', 5: 'r', 4: 'b', 3: 'n' }[m[2]] : ''), nullFEN = f => { const p = f.split(' '); p[1] = p[1] === 'w' ? 'b' : 'w'; p[3] = '-'; return p.join(' ') }
const numbered = (fen, s) => { if (typeof s === 'string') return fig(s); let [w, t] = moveNo(fen), n = parseInt(t), o = ''; s.forEach((m, i) => { o += (w ? n + '.' : i ? '' : n + '…') + fig(m) + ' '; if (!w) n++; w = !w }); return o }
let ear; function knock(take) { if (!pref('sounds', true)) return; ear ??= new AudioContext(); const t = ear.currentTime, o = ear.createOscillator(), g = ear.createGain(); o.type = 'triangle'; o.frequency.setValueAtTime(take ? 330 : 230, t); o.frequency.exponentialRampToValueAtTime(90, t + .06); g.gain.setValueAtTime(.35, t); g.gain.exponentialRampToValueAtTime(.001, t + .09); o.connect(g).connect(ear.destination); o.start(t); o.stop(t + .1) }

async function gameWindow(arg) {
  const X = { st: null, node: 0, view: arg.view || null, at: arg.view?.at ?? arg.i ?? 0, count: 0, kib: [], extra: [], train: null, calc: null, match: null, legal: [], opening: '' }
  X.n = i => X.st.nodes[i ?? X.node]; X.fen = () => X.n().f
  X.path = (i = X.node) => { const o = []; while (i > 0) { o.unshift(i); i = X.n(i).p } return o }
  X.position = () => { let o = [], i = X.node; while (i > 0 && X.n(i).u !== '0000') { o.unshift(X.n(i).u); i = X.n(i).p } return { fen: X.n(i).f, moves: o } }

  // Going through the game
  X.go = async (i, quiet) => {
    if (i == null || !X.n(i)) return; const was = X.node; X.node = i; X.rec?.(); if (X.calc && !quiet) X.calc = null
    if (X.train && !X.train.seen.has(i)) X.path(i).forEach(k => X.train.seen.add(k)), drawText()
    show(true); if (!quiet && i && X.n(i).p === was) knock(X.n(i).s.includes('x'))
    $('.nt .cur', text)?.classList.remove('cur'); const c = $(`.nt [data-n="${i}"]`, text); if (c) { c.classList.add('cur'); c.scrollIntoView({ block: 'nearest' }) } else if (!i) text.scrollTop = 0
    const fen = X.fen(); X.legal = B.legal = []; const [l, o] = await Promise.all([core('legal', { fen }), core('opening', { fen })]); if (X.fen() !== fen) return
    X.legal = l; B.legal = l; B.set({}, false); if (o) X.opening = o; if (!i) X.opening = X.st.opening || o || ''; status(); X.panel?.update('node'); X.chat?.moved(); think(); table5(); X.onNode?.()
  }
  function show(anim) {
    const n = X.n(), marks = [], arrows = []; for (const k of n.n) { if (k.t === 'sq') marks.push(...k.v); if (k.t === 'ar') arrows.push(...k.v) }
    B.set({ fen: n.f, marks: pref('arrows', true) ? marks : [], arrows: pref('arrows', true) ? arrows : [], best: [], last: n.u && n.u !== '0000' ? [sqOf(n.u), sqOf(n.u.slice(2))] : null }, anim)
  }
  X.next = () => X.go(X.n().c[0]); X.back = () => X.node && X.go(X.n().p); X.end = () => { let i = X.node; while (X.n(i).c.length) i = X.n(i).c[0]; X.go(i) }
  X.step = k => { let i = X.node; for (let a = 0; a < Math.abs(k); a++) i = k > 0 ? X.n(i).c[0] ?? i : i ? X.n(i).p : 0; if (i !== X.node) X.go(i) }

  // Changing it
  X.set = (st, node) => { X.st = st; if (st.review) X.review = st.review; A.dirty(st.edited); drawText(); X.panel?.update('game'); ribbon(); return X.go(node ?? st.node, true) }
  X.edit = async (what, f = {}) => { const r = await core('edit', { gid: X.st.gid, node: X.node, do: what, ...f }); await X.set(r); return r }
  X.play = async moves => { const l = [].concat(moves); let i = X.node; while (l.length) { const c = X.n(i).c.find(k => X.n(k).u === l[0]); if (c == null) break; i = c; l.shift() } const was = X.node; if (i !== was) await X.go(i, l.length > 0); if (l.length) { await X.edit('play', { moves: l }); knock(X.n().s.includes('x')) } }
  async function moved(from, to) {
    let l = X.legal.filter(m => m.m[0] === from && m.m[1] === to), m = l[0]; if (!m) return
    if (l.length > 1) { const p = await promotion(l); if (!p) return B.set({}, false); m = p }
    if (X.onMove && await X.onMove(m)) return
    if (X.train) { const c = X.n().c.find(k => X.n(k).u === m.u); if (c != null) return X.go(c); if (X.n().c.length) { toast(`${fig(m.s)} is not the move in the game. Try again.`); return B.redraw() } }
    await X.play(m.u)
  }
  const promotion = l => dialog('', h('div.bar', l.map(m => { const b = X.fen().split(' ')[1] === 'b' ? 8 : 0; return h('button.ib', { type: 'button', style: 'width:66px;height:66px', 'aria-label': m.s, html: pieceSVG(m.m[2] + b, pref('pieces', 'Classic')), onclick: e => { e.currentTarget.closest('dialog').pick(m) } }) })), [['Cancel', null]], { ready: f => $('dialog:last-of-type').pick = f })

  // Loading and saving
  async function load(st, node) { X.review = null; X.remarks = null; stopRemarks(X); chat.clear(); X.train = null; X.opening = st.opening || ''; if (X.extra.includes('Review')) { X.extra = []; if (X.side === 'Review') X.side = 'Notation' } await X.set(st, node ?? st.node ?? 0); attempt(() => side(X.side)); rechrome(playersOf(st.header)) }
  async function leave() {
    if (!X.st?.edited) return true
    const w = await dialog('Save the changes to this game?', h('p', 'What you changed is lost if you do not save it.'), [['Cancel', null], ['Don’t Save', 'no'], ['Save', 'yes', true]]); return w === 'yes' ? X.save() : w === 'no'
  }
  X.save = async asNew => {
    const own = X.st.db && /\.pgn$/i.test(X.st.db) && X.st.index != null && !asNew; let to = X.st.db
    if (!own) { if (!X.st.header.white && !X.st.header.black && !X.st.index) { const x = await headerDialog(X.st.header); if (!x) return false; await X.edit('header', { header: x }) } to = asNew ? await chooseDatabase('Save the Game in', 'Save') : await A.myGames(); if (!to) return false }
    const r = await core('save', { gid: X.st.gid, to, new: !own }); X.st = { ...X.st, edited: false, db: r.db, index: r.index }; A.dirty(false); remember(); ribbon(); status(); toast(own ? 'Saved.' : `Saved in ${r.db.split(/[\\/]/).pop().replace(/\.pgn$/i, '')}.`); return true
  }
  const remember = () => { if (X.st.db && X.st.index != null) setPref('lastGame', { db: X.st.db, i: X.st.index, node: X.node, view: X.view && { ...X.view, at: X.at } }) }
  const nav = async () => { if (!X.st?.db || X.st.index == null) return X.count = 0; await core('open', { db: X.st.db }); X.count = await core('view', { db: X.st.db, key: 'nav' + X.key, ...(X.view || { query: {} }) }) }
  X.key = Math.random().toString(36).slice(2, 7)
  const other = async d => {
    let i = X.at + d, r; while (i >= 0 && i < X.count) { r = (await core('rows', { db: X.st.db, key: 'nav' + X.key, from: i, n: 1 }))[0]; if (!r?.text) break; i += d } if (!r || i < 0 || i >= X.count) return toast(d > 0 ? 'This is the last game.' : 'This is the first game.')
    if (!await leave()) return; X.at = i; const { db, gid } = X.st; await load(await core('game', { db, i: r.i }), 0); core('drop', { gid }); remember()
  }
  const fresh = async f => { if (!await leave()) return false; X.view = null; X.count = 0; await load(await f()); }

  // The page
  const B = X.B = Board({ move: (a, b) => attempt(() => moved(a, b)), draw: (from, to, color) => attempt(() => X.edit('mark', { from, to, color })), wheel: d => X.step(d) })
  const navBar = h('div.nav', [['first', 'To the start', () => X.go(0)], ['left', 'One move back', () => X.back()], ['play', 'Replay', () => replay()], ['right', 'One move on', () => X.next()], ['last', 'To the end', () => X.end()], ['flip', 'Flip the board', () => B.flip()]].map(([i, t, f]) => h('button', { title: t, 'aria-label': t, onclick: f }, icon(i)))); B.el.append(navBar)
  const evalBar = h('div.eval', { role: 'img', 'aria-label': 'Evaluation' }, h('i'), h('b')), left = h('div.col', { style: 'flex-direction:row' }, evalBar, h('div.grow', { style: 'position:relative' }, B.el))
  const tabsBox = h('div'), text = h('div.body'), extraBox = h('div.col.grow', { hidden: true }), strip = h('div.sym'), bar = h('div', { style: 'display:flex;align-items:center;flex:none' }, h('div.grow', tabsBox)), card = h('div.card.grow', bar, text, extraBox, strip), engines = h('div.col.grow', { style: 'gap:7px;overflow:auto' }), ehd = h('div.panehd', h('span', 'Engines')), tb = h('div.card', { style: 'padding:8px 14px;margin-top:7px;flex:none', hidden: true })
  const P = X.panes = Arrange(left, [{ key: 'notation', title: 'Notation', el: h('div.col', card, tb), bar, side: 'right', h: '45%' }, { key: 'engines', title: 'Engines', el: h('div.col', ehd, engines), bar: ehd, side: 'right', h: '30%', on: false }]), stat = h('div.status')
  const chat = X.chat = Assistant(X), splitC = splitter('chat', chat.el, true, true); chat.el.hidden = splitC.hidden = true; $('#app').append(h('div.main', P.el, splitC, chat.el), stat)
  X.assistant = on => { on ??= chat.el.hidden; chat.el.hidden = splitC.hidden = !on; dispatchEvent(new Event('resize')); ribbon(); if (on) chat.open(); else B.el.querySelector('button')?.blur() }
  function layout(l = pref('layout', 'Standard')) {
    const v = { Standard: [52, 30], 'Big Board': [66, 26], 'Big Notation': [38, 22], 'Big Engine': [44, 58], 'Board Only': [100, 0] }[l] || [52, 30]; P.only(l === 'Board Only'); if (l !== pref('layout', 'Standard')) { if (v[0] < 100) P.size(100 - v[0], 'engines', v[1]); setPref('layout', l) }
    dispatchEvent(new Event('resize'))
  }
  function drawText() { text.className = 'body nt'; text.innerHTML = notation(X.st, X.train?.seen); $(`[data-n="${X.node}"]`, text)?.classList.add('cur') }
  text.addEventListener('click', e => { const t = e.target.closest('[data-n],[data-media],[data-link],[data-quiz]'); if (!t) return; const d = t.dataset; if (d.n) X.go(+d.n); else if (d.media) A.openWindow('report', { what: 'video', path: d.media }); else if (d.link) A.link(d.link); else { X.go(+d.quiz); side('Training') } })
  text.addEventListener('contextmenu', e => { const t = e.target.closest('[data-n]'); e.preventDefault(); if (t) X.go(+t.dataset.n); menu(e.clientX, e.clientY, moveMenu()) })
  const moveMenu = () => [{ t: 'Text After Move…', i: 'edit', f: () => X.comment(false) }, { t: 'Text Before Move…', i: 'edit', f: () => X.comment(true) }, null, { t: 'Promote Variation', i: 'arrow', f: () => X.edit('promote') }, { t: 'Delete Variation', i: 'trash', k: 'Del', f: () => X.edit('deleteVariation') }, { t: 'Delete the Moves After This', i: 'minus', f: () => X.edit('deleteRest') }, { t: 'Delete the Moves Before This', i: 'minus', f: () => X.edit('deletePrevious') }, null, { t: 'Delete Comments and Symbols Here', i: 'x', f: () => X.edit('clearNotes') }, { t: 'Copy the Position', i: 'copy', f: () => A.copy(X.fen()) }]
  X.comment = async before => { const was = wordsOf(X.n().n, before), t = h('textarea', { rows: 5, style: 'width:100%', value: was.join('\n') }); if (await dialog(before ? 'Text Before the Move' : X.node ? 'Text After the Move' : 'Text Before the Game', t, [['Cancel', false], ['OK', true, true]], { width: 460 })) await X.edit('comment', { s: t.value.trim(), before, shown: was }) }
  const sign = (t, tip, f, c) => h('button', { title: tip, 'aria-label': tip, style: c ? `color:${HUE[c]}` : '', onclick: () => attempt(f) }, typeof t === 'string' ? t : t); const sym = v => () => X.edit('symbol', { v })
  strip.append(sign('↑', 'Promote variation', () => X.edit('promote'), 'b'), sign('×', 'Delete variation', () => X.edit('deleteVariation'), 'r'), sign('↩', 'Undo', () => X.edit('undo'), 'b'), ...[1, 2, 3, 4, 5, 6, 8, 13, 10, 14, 15, 16, 17, 18, 19, 36, 40, 44, 132].map(v => sign(SYM[v], SYMNAME[v], sym(v))), sign(icon('chat', HUE.b), 'Text after the move', () => X.comment(false)), sign(icon('x', HUE.r), 'Delete comments and symbols here', () => X.edit('clearNotes')))

  // The panels on the right
  const TABS = ['Notation', 'Table', 'Training', 'Score Sheet', 'Openings Book', 'Reference']
  const side = X.show = async t => {
    if (!TABS.includes(t) && !X.extra.includes(t)) X.extra.push(t); if (X.side !== t) X.panel?.close?.(); const same = X.side === t && X.panel; X.side = t
    tabsBox.replaceChildren(pills([...TABS, ...X.extra], t, x => attempt(() => side(x)))); $('.on', tabsBox)?.scrollIntoView({ block: 'nearest', inline: 'nearest' }); text.hidden = t !== 'Notation'; strip.hidden = t !== 'Notation'; extraBox.hidden = t === 'Notation'; if (TABS.includes(t)) setPref('side', t)
    if (t === 'Notation') { X.panel = null; return } if (same) return X.panel.update('game'); extraBox.replaceChildren(); X.panel = PANELS[t](X, extraBox); await X.panel.update('game')
  }
  X.closePanel = () => { const t = X.side; X.extra = X.extra.filter(x => x !== t); return side('Notation') }

  // Engines
  const setBar = v => { const w = wins(v) * 100; evalBar.firstChild.style.height = (B.flipped ? 100 - w : w) + '%'; evalBar.lastChild.textContent = evalText(v).replace(/^\+/, ''); evalBar.lastChild.style.cssText = (w > 50) !== B.flipped ? 'bottom:3px;color:#222' : 'top:3px;color:#eee' }
  let quiet, quietAt = 0
  async function think() {
    const hush = !!(X.train || X.match || X.calc); for (const k of X.kib) k.run(hush)
    evalBar.hidden = !pref('evalBar', false); const my = ++quietAt, arrows = pref('bestArrows', false) && !hush; if ((!pref('evalBar', false) || hush) && !arrows) { quiet?.stop(); return }
    if (X.kib.length && !arrows) return; try { quiet ??= Engine(null, { threads: 2, hash: 64 }); if (quiet.then) quiet = await quiet } catch { quiet = null; return } if (my !== quietAt || quiet.dead) return
    const fen = X.fen(), a = await quiet.go({ ...X.position(), ms: 250 }); if (!a || my !== quietAt) return; if (!X.kib.length) setBar(a)
    if (arrows) { const best = a.move ? [[sqOf(a.move), sqOf(a.move.slice(2)), ARROW.b]] : []; B.set({ best }, false); if (!X.n().k) { const o = await quiet.go({ fen: nullFEN(fen), ms: 250 }); if (!o || my !== quietAt) return; if (o.move) best.push([sqOf(o.move), sqOf(o.move.slice(2)), ARROW.r]); B.set({ best }, false) } }
  }
  X.kibitzer = async id => {
    const E = await Engine(id), k = { E, lines: pref('lines', 3), on: true, threat: false, stamp: 0 }, name = h('b.grow', E.name), score = h('b', { style: 'font-size:17px;min-width:62px' }), info = h('span.dim.small'), out = h('div.eng.grow'), ib = (i, t, f) => h('button.ib', { title: t, 'aria-label': t, onclick: () => attempt(f) }, icon(i)), pause = ib('pause', 'Pause or go on', () => { k.on = !k.on; pause.replaceChildren(icon(k.on ? 'pause' : 'play')); k.run() })
    k.el = h('div.card.grow', { style: 'min-height:92px' }, h('div.bar.pad', { style: 'padding:5px 8px 5px 14px;flex-wrap:nowrap' }, score, name, info, ib('minus', 'One line less', () => { k.lines = Math.max(1, k.lines - 1); setPref('lines', k.lines); k.run() }), ib('plus', 'One line more', () => { k.lines = Math.min(8, k.lines + 1); setPref('lines', k.lines); k.run() }), pause, ib('x', 'Remove this engine', () => X.dismiss(k))), out)
    k.run = async hush => {
      if (hush || !k.on) { E.stop(); if (hush) { out.replaceChildren(h('span.dim', 'Hidden while you train or play.')); score.textContent = '' } return } if (k.threat && X.n().k) k.threat = false
      const my = ++k.stamp, pos = k.threat ? { fen: nullFEN(X.fen()), moves: [] } : X.position(), fen = k.threat ? pos.fen : X.fen(); let last = 0, hold
      const draw = async l => {
        last = Date.now(); const s = await Promise.all(l.map(x => core('line', { fen, moves: x.pv.slice(0, 24) }))); if (my !== k.stamp || E.dead) return; if (!k.threat && l[0].depth >= 20 && l[0].depth > (k.kept?.[fen] || 0)) { k.kept = { [fen]: l[0].depth }; core('liveKeep', { fen, cp: l[0].cp ?? 0, mate: l[0].mate ?? null, depth: l[0].depth, source: E.name, pv: l[0].pv.slice(0, 12) }).catch(() => {}) } k.best = l.map((x, i) => ({ ...x, san: s[i].s })); score.textContent = evalText(l[0]); info.textContent = `Depth ${l[0].depth}  ${l[0].nps > 1e6 ? (l[0].nps / 1e6).toFixed(1) + ' MN/s' : Math.round(l[0].nps / 1e3) + ' kN/s'}`; name.textContent = E.name + (k.threat ? ', threat' : '')
        out.replaceChildren(...l.map((x, i) => h('div.l', { title: 'Click to play the first move, double-click to add the line', onclick: () => !k.threat && x.pv[0] && attempt(() => X.play(x.pv[0])), oncontextmenu: e => { e.preventDefault(); menu(e.clientX, e.clientY, [{ t: 'Add the Line to the Game', i: 'plus', on: !k.threat, f: () => X.edit('play', { moves: x.pv.slice(0, 24) }).then(() => X.go(X.path().at(-Math.min(24, x.pv.length)) ? X.n(X.path().at(-Math.min(24, x.pv.length))).p : X.node, true)) }, { t: 'Copy the Line', i: 'copy', f: () => A.copy(numbered(fen, s[i].s)) }]) } }, h('b', evalText(x)), ' ' + numbered(fen, s[i].s)))); if (k === X.kib[0] && !k.threat) setBar(l[0])
      }
      if (!X.legal.length) { E.stop(); out.replaceChildren(h('span.dim', X.n().k ? 'Checkmate.' : 'No moves.')); score.textContent = ''; return }
      attempt(() => E.go({ ...pos, lines: Math.min(k.lines, X.legal.length) }, l => { if (my !== k.stamp || !l[0]?.pv.length) return; clearTimeout(hold); const w = 200 - (Date.now() - last); w <= 0 ? draw(l) : hold = setTimeout(() => draw(l), w) }))
    }
    E.onEnd = () => { toast(E.name + ' has stopped.'); X.dismiss(k) }; X.kib.push(k); engines.append(k.el); room(); setPref('kibitzer', true); k.run(); ribbon()
  }
  X.dismiss = k => { k.E.onEnd = null; if (!k.E.dead) k.E.close(); k.el.remove(); X.kib = X.kib.filter(x => x !== k); if (!X.kib.length) setPref('kibitzer', false); room(); ribbon(); think() }
  const room = () => { P.show('engines', !!X.kib.length) }
  const toggleEngine = () => X.kib.length ? [...X.kib].forEach(X.dismiss) : X.kibitzer()
  const threat = async () => { if (!X.kib.length) await X.kibitzer(); const k = X.kib[0]; k.threat = !k.threat; k.run(); ribbon() }
  async function online7(fen) {   // up to 7 pieces, from Lichess, when the tables on this PC do not have the position
    try {
      const t = JSON.parse(await A.fetch('https://tablebase.lichess.ovh/standard', { fen })), v = c => /^(maybe-|syzygy-)?win$/.test(c) ? 1 : /^(maybe-|syzygy-)?loss$/.test(c) ? -1 : 0
      return t.moves.length && t.category !== 'unknown' ? { result: v(t.category), moves: t.moves.map(m => ({ u: m.uci, s: m.san, result: -v(m.category), distance: Math.abs(m.dtz || 0) })) } : {}
    } catch { return {} }
  }
  async function table5() {   // the endgame tables, when few pieces are left
    const fen = X.fen(), few = readFEN(fen).filter(Boolean).length <= 7; if (!few || X.train || X.match || X.calc) return tb.hidden = true; let r = await core('tablebase', { fen }); if (!r.moves) r = await online7(fen); if (X.fen() !== fen) return
    tb.hidden = !r.moves; if (r.moves) tb.replaceChildren(h('b', r.result ? ((r.result > 0) === (X.fen().split(' ')[1] === 'w') ? 'White wins' : 'Black wins') : 'Draw'), h('span.dim', '  Endgame tables'), h('div.chips', { style: 'margin-top:5px' }, r.moves.slice(0, 12).map(m => h('button.chip', { title: { 1: 'Wins', 0: 'Draws', '-1': 'Loses' }[m.result], style: `color:${HUE[{ 1: 'g', 0: 'b', '-1': 'r' }[m.result]]}`, onclick: () => attempt(() => X.play(m.u)) }, m.result && m.distance ? `${fig(m.s)}  ${m.distance}` : fig(m.s)))))
  }
  function status() { const x = X.st; stat.replaceChildren(h('span', X.opening), h('span.push', x.db ? `${x.db.split(/[\\/]/).pop().replace(/\.\w+$/, '')}${X.count ? `, ${num(X.at + 1)} of ${num(X.count)}` : ''}` : 'Not saved yet'), x.edited ? h('span', 'Edited') : '') }

  // Longer jobs
  const mainFens = () => [0, ...X.st.main.filter(i => i)].map(i => X.n(i).f)
  X.reviewGame = async ms => { const f = mainFens(); if (f.length < 3) return toast('Load or play a game first.'); await busy('Reviewing the game…', 'judge', async step => { X.verdicts = await judge(f, ms || 300, step, true); const st = await core('edit', { gid: X.st.gid, node: X.node, do: 'review', verdicts: X.verdicts }); X.walking = false; X.find = null; X.found = null; await X.set(st, X.node) }); await side('Review'); await keepReview(X); remark(X) }
  const analyse = async () => { const f = mainFens(); if (f.length < 3) return toast('Load or play a game first.'); const s = select([['300', 'Quick, a third of a second a move'], ['1000', 'Good, a second a move'], ['5000', 'Deep, five seconds a move']], '1000'); if (await dialog('Full Analysis', [h('p.dim', 'The engine goes through the game and writes better moves, symbols and comments into it.'), field('How deep', s)], [['Cancel', false], ['Start', true, true]])) await busy('Analysing the game…', 'judge', async step => { const v = await judge(f, +s.value, step); await X.edit('annotate', { verdicts: v }) }) }
  let timer; const replay = X.replay = () => { if (timer) { clearInterval(timer); timer = null } else { X.next(); timer = setInterval(() => X.n().c.length ? X.next() : replay(), pref('pace', 1500)) } navBar.children[2].replaceChildren(icon(timer ? 'pause' : 'play')); X.playing = !!timer; if (X.side === 'Review') X.panel?.update('node'); ribbon() }
  const training = on => { X.train = on ? { seen: new Set(X.path()) } : null; drawText(); think(); ribbon(); if (on) toast('The moves are hidden. Play them on the board.') }
  const repertoire = async (black, whole) => { const p = X.path().length; if (!whole && !p) return toast('Go to a move first.'); const db = await A.repertoire(black); if (whole) await core('repertoireAdd', { db, black, gid: X.st.gid }); else { const g = await core('new', { fen: X.n(0).f }); await core('edit', { gid: g.gid, node: 0, do: 'play', moves: X.path().map(i => X.n(i).u) }); await core('repertoireAdd', { db, black, gid: g.gid }); core('drop', { gid: g.gid }) } toast(`Added to your repertoire with ${black ? 'Black' : 'White'}.`) }
  const goTo = async () => { const n = parseInt(await askText('Go to Move', '', 'Move number')); if (n) { const i = X.st.main.find(i => i && moveNo(X.n(X.n(i).p).f)[1].startsWith(n + '.')) ?? X.st.main.at(-1); X.go(i) } }
  const pgn = () => core('write', { gid: X.st.gid }), copyGame = async () => { A.copy(await pgn()); toast('Game copied.') }
  const pasteGame = async () => { const s = (await A.paste()).trim(); if (!s) return toast('Nothing to paste.'); await fresh(() => /^([1-8pnbrqk]+\/){7}\S+ [wb]/i.test(s) ? core('new', { fen: s }) : core('pgn', { pgn: s })) }
  const setup = async () => { const f = await setupDialog(X.fen()); if (f) await fresh(() => core('new', { fen: f })) }
  const data = async () => { const x = await headerDialog(X.st.header); if (x) { await X.edit('header', { header: x }); rechrome(playersOf(X.st.header)) } }
  const exportAs = async kind => { if (await A.exportText(playersOf(X.st.header).replace(/[\\/:*?"<>|]/g, ' ') + '.' + kind, kind === 'pgn' ? await pgn() : webPage(X))) toast('Exported.') }
  const tog = (k, d) => () => { setPref(k, !pref(k, d)); B.redraw(); show(false); drawText(); think(); ribbon() }, bigger = d => () => { setPref('noteSize', clamp(pref('noteSize', 14.5) + d, 10, 28)); document.documentElement.style.setProperty('--note', pref('noteSize') + 'px') }
  X.tables = async fen => { const r = await core('tablebase', { fen }); return r.moves ? r : online7(fen) }; X.training = training; X.think = think; X.fresh = fresh; X.load = load; X.openReport = (what, f = {}) => A.openWindow('report', { what, db: X.st.db, fen: X.fen(), ...f })

  // The ribbon
  const record = async db => Recorder(X, db || (/\.pgn$/i.test(X.st.db || '') ? X.st.db : await A.myGames()))
  const ribbon = X.ribbon = () => rechrome(playersOf(X.st.header))
  const newMenu = () => [{ t: 'New Game', i: 'board', f: () => fresh(() => core('new', {})) }, { t: 'Position Setup…', i: 'gear', f: setup }, { t: 'Open Database…', i: 'db', f: openAny }]
  const it = (t, i, f, o) => ({ t, i, f, ...o }), kb = () => X.kib.length > 0
  chrome('', [{ t: 'Save', i: 'save', f: () => X.save() }, { t: 'Undo', i: 'undo', f: () => X.edit('undo') }, { t: 'Redo', i: 'redo', f: () => X.edit('redo') }, { t: 'Assistant', i: 'chat', f: () => X.assistant() }],
    () => [it('New Game', 'board', newMenu()[0].f), it('Open…', 'open', openAny), null, it('Save', 'save', () => X.save(), { k: 'Ctrl S' }), it('Save As a New Game…', 'save', () => X.save(true)), it('Export as PGN…', 'arrow', () => exportAs('pgn')), it('Export as a Web Page…', 'globe', () => exportAs('html')), it('Print Game', 'print', async () => { await side('Notation'); A.print() }), it('Send by E-mail', 'mail', async () => A.mail(playersOf(X.st.header), await pgn())), it('Online Games…', 'globe', () => onlineGames()), ...helpMenu], {
    Home: () => [['Clipboard', [it('Paste Game', 'paste', pasteGame, { big: true }), it('Copy Game', 'copy', copyGame), it('Copy Position', 'copy', () => { A.copy(X.fen()); toast('Position copied.') }), it('Paste Position', 'paste', pasteGame)]],
      ['Game', [it('New Game', 'board', null, { big: true, m: newMenu }), it('Undo', 'undo', () => X.edit('undo'), { on: X.st?.undo }), it('Redo', 'redo', () => X.edit('redo'), { on: X.st?.redo }), it('Game Data', 'info', data)]],
      ['Engines', [it(kb() ? 'Stop Engine' : 'Default Engine', 'chip', toggleEngine, { big: true, lit: kb(), c: 'g' }), it('Add Engine', 'plus', async () => { const l = await A.engines(); const r = [...document.querySelectorAll('.rb,.rs')].find(b => b.textContent.startsWith('Add Engine')).getBoundingClientRect(); menu(r.left, r.bottom, l.filter(e => e.program).map(e => ({ t: e.name, i: 'chip', f: () => X.kibitzer(e.id) }))) }, { c: 'g' }), it('Remove All', 'minus', () => [...X.kib].forEach(X.dismiss), { on: kb(), c: 'r' }), it('Engine Management', 'gear', engineDialog)]],
      ['Database', [it('Previous Game', 'left', () => other(-1), { big: true, on: X.at > 0 && X.count > 0 }), it('Next Game', 'right', () => other(1), { big: true, on: X.at < X.count - 1 }), it('Games List', 'list', () => A.openWindow('list', { db: X.st.db }), { big: true, on: !!X.st?.db, c: 'o' })]]],
    Board: () => [['Video', [it('Record Video', 'cam', () => record(), { big: true, c: 'r', lit: !!X.recorder })]], ['Position', [it('Set Up', 'board', setup, { big: true }), it('Flip', 'flip', () => { B.flip(); think() }, { big: true }), it('Go to Move', 'arrow', goTo), it(timer ? 'Stop Replay' : 'Replay', timer ? 'pause' : 'play', replay, { lit: !!timer }), it('Full Screen', 'full', () => A.fullScreen())]],
      ['Variations', [it('Promote', 'arrow', () => X.edit('promote')), it('Delete', 'trash', () => X.edit('deleteVariation'), { c: 'r' }), it('End Variation', 'undo', () => { let i = X.node; while (i && X.n(X.n(i).p).c[0] === i) i = X.n(i).p; X.go(i ? X.n(i).p : 0) }), it('Delete After', 'minus', () => X.edit('deleteRest'), { c: 'r' }), it('Delete Before', 'minus', () => X.edit('deletePrevious'), { c: 'r' }), it('Delete All Variations', 'x', () => X.edit('clearVariations'), { c: 'r' })]],
      ['Text', [it('Text After Move', 'chat', () => X.comment(false), { big: true }), it('Text Before Move', 'chat', () => X.comment(true)), it('Symbols', 'star', null, { m: () => Object.keys(SYMNAME).map(v => ({ t: `${SYM[v]}   ${SYMNAME[v]}`, f: sym(+v) })) }), it('Delete All Commentary', 'x', () => X.edit('clearAll'), { c: 'r' })]],
      ['Repertoire', [it('Add Line', 'book', null, { big: true, c: 'o', m: () => [it('Line up to Here, White', 'plus', () => repertoire(false)), it('Line up to Here, Black', 'plus', () => repertoire(true)), it('Whole Game, White', 'plus', () => repertoire(false, true)), it('Whole Game, Black', 'plus', () => repertoire(true, true))] }), it('Open Repertoire', 'book', () => A.openWindow('report', { what: 'repertoire', black: B.flipped }), { big: true, c: 'o' })]]],
    Training: () => [['Play', [it('Play the Engine', 'pc', () => side('Play'), { big: true, c: 'g', lit: !!X.match }), it('Endgames', 'target', () => side('Endgames'), { c: 'o' }), it('My Puzzles', 'star', () => A.openWindow('report', { what: 'puzzles' }), { c: 'y' }), it('My Progress', 'chart', () => A.openWindow('report', { what: 'progress' }))]], ['This Game', [it('Hide the Moves', 'cup', () => training(!X.train), { big: true, lit: !!X.train, c: 'o' }), it('Show Next Move', 'right', () => X.next()), it('Show Solution', 'bulb', () => training(false), { on: !!X.train }), it('Calculation', 'target', () => side('Calculation'))]], ['Openings', [it('Train Repertoire', 'book', () => A.openWindow('report', { what: 'repertoire', black: B.flipped }), { big: true, c: 'o' })]]],
    Analysis: () => [['Game', [it('Game Review', 'star', () => X.reviewGame(), { big: true, c: 'y' }), it('Full Analysis', 'chip', analyse, { big: true, c: 'g' }), it('Assistant', 'chat', () => X.assistant(), { big: true, lit: !chat.el.hidden, tip: 'Ask about the game (Ctrl J)' })]], ['Position', [it('Show Threat', 'target', threat, { lit: X.kib[0]?.threat, c: 'r' }), it('Best Move Arrows', 'arrow', tog('bestArrows', false), { lit: pref('bestArrows', false) }), it('Evaluation Bar', 'chart', tog('evalBar', false), { lit: pref('evalBar', false) }), it('Plans', 'bulb', () => side('Plans'), { c: 'y' }), it('Monte Carlo', 'dice', () => side('Monte Carlo'), { c: 'p' }), it('Evaluation Graph', 'chart', () => X.review ? side('Review') : X.reviewGame(), { c: 'g' })]],
      ['Openings', [it('Openings Book', 'book', () => side('Openings Book'), { big: true, c: 'o' }), it('Opening Report', 'chart', () => X.openReport('opening'), { on: !!X.st?.db }), it('Novelty', 'star', novelty, { on: !!X.st?.db }), it('Similar Positions', 'search', () => X.openReport('similar'), { on: !!X.st?.db })]]],
    View: () => [P.ribbon(), ['Layout', ['Standard', 'Big Board', 'Big Notation', 'Big Engine', 'Board Only'].map(l => it(l, 'board', () => { layout(l); ribbon() }, { lit: pref('layout', 'Standard') === l }))], ['Board', [it('Colours', 'board', null, { m: () => Object.keys(THEMES).map(t => ({ t, f: () => { setPref('board', t); B.redraw() } })) }), it('Pieces', 'pc', null, { m: () => Object.keys(PIECES.styles).map(t => ({ t, f: () => { setPref('pieces', t); B.redraw() } })) }), it('Coordinates', 'info', tog('coords', true), { lit: pref('coords', true) }), it('Arrows', 'arrow', tog('arrows', true), { lit: pref('arrows', true) }), it('Sounds', 'play', tog('sounds', true), { lit: pref('sounds', true) })]],
      ['Notation', [it('Larger Text', 'plus', bigger(1)), it('Smaller Text', 'minus', bigger(-1)), it('Figurines', 'star', tog('figurines', true), { lit: pref('figurines', true) }), it('Clock Times', 'info', tog('clocks', false), { lit: pref('clocks', false) }), it('Language', 'globe', null, { m: () => LANGS.map(([v, t]) => ({ t, i: pref('language', 0) === v ? 'check' : null, f: () => { setPref('language', v); drawText() } })) })]], ['Window', [it('Appearance', 'sun', null, { m: () => ['system', 'light', 'dark'].map(v => ({ t: { system: 'Same as Windows', light: 'Light', dark: 'Dark' }[v], f: () => { setPref('appearance', v); A.appearance(v) } })) }), it('Options', 'gear', () => optionsDialog(() => dispatchEvent(new Event('look')))), it('Full Screen', 'full', () => A.fullScreen())]]]
  })
  const novelty = async () => { const r = await busy('Looking for the novelty…', 'novelty', async () => core('novelty', { db: X.st.db, pgn: await pgn() })); if (r.node >= 0) { await X.go(r.node); toast(`${fig(X.n().s)} is new. ${num(r.before.length)} games reached the position before it.`) } else toast('Every move of this game has been played before.') }

  addEventListener('look', () => { B.redraw(); show(false); drawText(); think() })
  addEventListener('keydown', e => {
    if (/INPUT|TEXTAREA|SELECT/.test(e.target.tagName) || $('dialog[open]') || $('.menu')) return; const c = e.ctrlKey || e.metaKey, k = e.key.length === 1 ? e.key.toLowerCase() : e.key; if (e.target.closest?.('.t') && /Arrow|Home|End|Enter/.test(k)) return
    const f = c ? { s: () => X.save(), z: () => X.edit('undo'), y: () => X.edit('redo'), f: () => B.flip(), e: toggleEngine, g: goTo, j: () => X.assistant(), n: newMenu()[0].f, o: openAny, c: getSelection().isCollapsed && copyGame, v: pasteGame, F10: () => other(-1) }[k]
      : { ArrowRight: X.next, ArrowLeft: X.back, ArrowDown: () => X.step(10), ArrowUp: () => X.step(-10), Home: () => X.go(0), End: X.end, '*': replay, t: threat, F10: () => other(1), F11: () => A.fullScreen(), Delete: () => X.edit('deleteVariation'), Escape: () => X.train && training(false) }[k]
    if (!f) return; e.preventDefault()
    if (!c && /Arrow|Home|End/.test(k) && X.side === 'Review' && X.review && !X.walking) { X.walking = true; return attempt(async () => { await (k === 'ArrowRight' && !X.n().c.length ? X.go(X.st.main.find(i => i)) : f()); X.panel?.update('game') }) }   // the keys step into the review
    attempt(f)
  })
  on('closing', () => attempt(async () => { if (await leave()) A.closeNow() })); addEventListener('pagehide', () => { remember(); X.kib.forEach(k => k.E.close()) })
  room(); evalBar.hidden = !pref('evalBar', false); X.side = pref('side', 'Notation'); if (!TABS.includes(X.side)) X.side = 'Notation'
  if (pref('layout') === 'Board Only') setPref('layout', 'Standard')
  let st; try { st = arg.merge ? await core('merge', arg.merge) : arg.db ? (await core('open', { db: arg.db }), await core('game', { db: arg.db, i: arg.i, node: arg.node })) : arg.pgn ? await core('pgn', { pgn: arg.pgn }) : await core('new', { fen: arg.fen }) } catch (e) { toast(e.message); st = await core('new', {}) }
  if (st.header.black && pref('onlineName') && st.header.black.toLowerCase() === pref('onlineName').toLowerCase()) B.flip(true)
  if (arg.prep) { setPref('reference', arg.prep.db); X.prep = { player: arg.prep.player, color: arg.prep.color } }
  await load(st, arg.node ?? st.node); await nav(); status(); ribbon(); remember(); X.ready = true; window.X = X; if (arg.record) attempt(() => record(arg.record)); if (arg.prep) { if (arg.prep.color === 1) B.flip(true); if (X.side !== 'Reference') X.show('Reference') }; if (arg.level) X.level = arg.level; if (arg.panel) attempt(() => X.show(arg.panel)); if (arg.tour) setTimeout(boardTour, 400); if (arg.review) attempt(() => X.reviewGame()); if (pref('kibitzer', false) && !arg.panel) attempt(() => X.kibitzer())
}
/** The game as one page that opens in any browser. */
const webPage = X => `<!doctype html><meta charset="utf-8"><title>${esc(playersOf(X.st.header))}</title><style>body{font:17px/1.7 Georgia,serif;max-width:720px;margin:40px auto;padding:0 20px;color:#222}.m{font-weight:bold}.com{color:#1f4fa3}.sy{color:#c0392b}.var{margin:4px 0 4px 22px;font-size:15px}.dim{color:#777}.hd{text-align:center;margin-bottom:20px}button{display:none}</style>${notation(X.st)}`

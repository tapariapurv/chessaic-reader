// What the tabs beside the board show. PANELS[name](X, box) → {update('node'|'game'), close?}
/** The moves of a book or a database as a table; a click plays one. */
const known = m => m.mate != null || m.cp != null
const moveTable = (l, play, first, ev = l.some(known)) => h('table.g', h('tr', ['Move', first || 'Games', 'White · Draw · Black', 'Score', 'Elo', ev && 'Eval'].filter(Boolean).map((t, i) => h(i === 1 || i > 2 ? 'th.n' : 'th', t))), l.map(m => h('tr.a', { tabIndex: 0, onclick: () => attempt(() => play(m)), onkeydown: e => e.key === 'Enter' && attempt(() => play(m)) },
  h('td', h('b', { style: m.avoid ? `color:${HUE.r}` : m.main ? `color:${HUE.g}` : '' }, fig(m.s)), m.sym ? h('span.sy', SYM[m.sym] || '') : null), h('td.n', num(m.games)), h('td', { style: 'min-width:120px' }, m.games ? scoreBar({ white: m.white, draws: m.draws, black: m.black }) : null), h('td.n', m.games ? pct(m.score > 1 ? m.score : m.score * 100) : ''), h('td.n', m.elo || ''), ev ? h('td.n', known(m) ? evalText(m) : '') : null)))
const facts = l => h('div.tiles', l.map(([t, v]) => h('div.tile', h('b', v), t)))
/** A line through values from 0 to 1. */
const graph = (v, at, pick) => { const W = 600, H = 120, x = i => i / Math.max(1, v.length - 1) * W, d = v.map((y, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)} ${(H - y * H).toFixed(1)}`).join(''); return h('div', { style: 'border-radius:8px;overflow:hidden;background:#3a3f47;height:120px;cursor:pointer', onclick: e => { const r = e.currentTarget.getBoundingClientRect(); pick(Math.round((e.clientX - r.left) / r.width * (v.length - 1))) }, html: `<svg viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" style="width:100%;height:100%"><path d="${d}L${W} ${H}L0 ${H}Z" fill="#f4f4f2"/><path d="M0 ${H / 2}H${W}" stroke="#8888" /><path d="M${x(at)} 0V${H}" stroke="${HUE.b}" stroke-width="2" vector-effect="non-scaling-stroke"/></svg>` }) }

function columns(sheet) {
  return (X, el) => {
    const b = h('div.body'); el.append(b)
    const draw = () => {
      const m = X.st.main.filter(i => i), rows = []; for (const i of m) { const n = X.n(i), [w, t] = moveNo(X.n(n.p).f), c = h('td', { 'data-n': i, style: `cursor:default;padding:4px 10px;width:42%${i === X.node ? ';background:var(--sel);color:var(--accent);border-radius:6px' : ''}`, onclick: () => X.go(i) }, h('b', { style: sheet ? 'font:italic 17px "Segoe Print","Bradley Hand",cursive' : '' }, X.train && !X.train.seen.has(i) ? '…' : fig(n.s)), sheet ? null : h('span.sy', n.n.filter(k => k.t === 'sym').flatMap(k => k.v).map(v => SYM[v] || '').join(''))); if (w || !rows.length) rows.push([t.replace(/\D/g, ''), w ? c : h('td'), w ? h('td') : c]); else rows.at(-1)[2] = c }
      const x = X.st.header; b.replaceChildren(sheet ? h('div', { style: 'margin-bottom:12px' }, facts([['White', x.white || '–'], ['Black', x.black || '–'], ['Event', x.event || '–'], ['Date', x.date || '–'], ['Result', x.result || '*']].map(([a, v]) => [a, h('span', { style: 'font-size:14px' }, v)]))) : null, h('table.g', { style: 'max-width:460px;margin:auto' }, rows.map(([n, w, k]) => h('tr', h('td.dim', { style: 'width:44px' }, n), w, k))))
      $(`[data-n="${X.node}"]`, b)?.scrollIntoView({ block: 'nearest' })
    }
    return { update: draw }
  }
}

const PANELS = {
  Table: columns(false), 'Score Sheet': columns(true),

  Training(X, el) {
    const b = h('div.body'); el.append(b); let q = null, node = -1, done = null, hints = 0, points = 0, t0 = 0, tick
    const draw = () => {
      if (!q) { const l = X.st.nodes.flatMap((n, i) => n.n.some(k => k.t === 'quiz') ? [i] : []); return b.replaceChildren(l.length ? h('div', h('h2', 'Training questions in this game'), l.map(i => h('div.item', h('div', h('b', i ? moveNo(X.n(X.n(i).p).f)[1] + ' ' + fig(X.n(i).s) : 'Start'), h('span.dim', num(X.n(i).n.find(k => k.t === 'quiz').points) + ' points')), btn('Answer', () => X.go(i), true)))) : empty('cup', 'No questions here', 'This game has no training questions. You can still hide its moves and find them yourself.', btn(X.train ? 'Show the Moves' : 'Hide the Moves', () => { X.training(!X.train); draw() }, true))) }
      const left = q.seconds ? Math.max(0, q.seconds - Math.floor((Date.now() - t0) / 1000)) : 0
      b.replaceChildren(h('h1', q.q || 'What would you play?'), h('p.dim', done ? '' : 'Play your move on the board.', q.seconds && !done ? h('b', ` ${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}`) : null), q.hints.slice(0, hints).map((s, i) => h('p', h('b', `Hint ${i + 1}: `), s)),
        done ? h('div', h('h2', { style: `color:${done.points > 0 ? HUE.g : HUE.r}` }, `${fig(done.s)}: ${done.points > 0 ? done.points + ' points' : 'no points'}`), h('p', done.feedback || ''), h('h2', 'The answers'), h('table.g', q.answers.map(a => h('tr', h('td', h('b', fig(a.s))), h('td.n', a.points), h('td', a.feedback || '')))), h('p', btn('Show the Game', () => X.show('Notation')), ' ', btn('Next Question', () => { const n = X.st.nodes.findIndex((k, i) => i > X.node && k.n.some(z => z.t === 'quiz')); n > 0 ? X.go(n) : toast('That was the last question.') }, true)))
          : h('p', hints < q.hints.length ? btn('Hint', () => { hints++; draw() }) : null, ' ', btn('Show the Answer', () => answer({ s: 'Solution', points: 0 }))), h('p.dim', `${points} points so far`))
    }
    const answer = a => { done = a; points += a.points || 0; clearInterval(tick); X.onMove = null; draw() }
    return { update() {
      if (node === X.node && q) return; node = X.node; q = X.n().n.find(k => k.t === 'quiz') || null; done = null; hints = 0; clearInterval(tick); X.onMove = null
      if (q) { t0 = Date.now(); if (q.seconds) tick = setInterval(() => done ? 0 : draw(), 1000); X.onMove = async m => { answer({ s: m.s, points: 0, feedback: 'This move is not among the answers.', ...(q.answers.find(a => a.u === m.u) || {}) }); X.B.redraw(); return true } } draw()
    }, close() { clearInterval(tick); X.onMove = null } }
  },

  'Openings Book'(X, el) {
    const b = h('div.body'), bar = h('div.bar.pad'); el.append(bar, b); let stamp = 0, seen
    // Let's Check: the deepest evaluation known, and a way to ask for one
    const check = ({ eval: e, visits }, fen) => h('div.bar.pad', { style: 'padding-left:0;padding-right:0' }, e ? [h('b', { style: 'font-size:17px' }, evalText(e)), h('span.grow', fig(e.line)), h('span.dim.small', { title: visits > 1 ? `You have looked at this position ${visits} times` : '' }, `Depth ${e.depth}, ${e.source}`)] : h('span.dim.grow', 'Nobody has analysed this position yet.'), btn('Ask for Analysis', async () => { await A.fetch('https://www.chessdb.cn/cdb.php', { action: 'queue', board: fen }); toast('The Chess Cloud Database is analysing this position. Look again in a minute.'); setTimeout(() => fen === X.fen() && draw(), 45000) }))
    const src = () => pref('bookSource', 'Own'), draw = async () => {
      const my = ++stamp, fen = X.fen(), s = src(); bar.replaceChildren(select([['Own', 'Openings book (built in)'], ['Masters', 'Online: master games'], ['Players', 'Online: all players'], ['File', pref('book') ? 'Book: ' + pref('book').split(/[\\/]/).pop() : 'A book on this PC']], s, async v => { if (v === 'File' && !pref('book')) { const p = await A.chooseFile('ctg'); if (!p) return draw(); setPref('book', p) } setPref('bookSource', v); draw() }), s === 'File' ? btn('Choose Another…', async () => { const p = await A.chooseFile('ctg'); if (p) { setPref('book', p); draw() } }) : null, h('b', { style: 'margin-left:auto' }, X.opening))
      await wait(120); if (my !== stamp) return
      try {
        let l, games = [], live = null; if (s === 'File' || s === 'Own') l = await core('book', { fen, path: s === 'Own' ? '' : pref('book') }); else {
          const got = f => f.then(x => x, e => { why = e; return null }), cdb = a => A.fetch('https://www.chessdb.cn/cdb.php', { action: a, board: fen }); let why
          const [t, cloud, all, pv] = await Promise.all([got(A.fetch(`https://explorer.lichess.org/${s === 'Masters' ? 'masters' : 'lichess'}`, { fen, moves: 20, topGames: s === 'Masters' ? 15 : 4 })), A.fetch('https://lichess.org/api/cloud-eval', { fen, multiPv: 5 }).catch(() => null), got(cdb('queryall')), got(cdb('querypv'))]); if (my !== stamp) return
          live = await core('live', { fen, explorer: t, cloud, all, pv, again: fen === seen }); seen = fen; l = live.moves; games = t ? JSON.parse(t).topGames || [] : []; if (why && !l.length) throw why
        } if (my !== stamp) return
        b.replaceChildren(live ? check(live, fen) : '', l.length ? moveTable(l, m => X.play(m.u)) : empty('book', 'Out of book', 'No games are known from this position.'), games.length ? h('div', h('h2', 'Top games'), h('table.g', games.map(g => h('tr.a', { onclick: () => attempt(async () => A.openWindow('board', { pgn: await A.fetch(s === 'Masters' ? 'https://explorer.lichess.org/masters/pgn/' + g.id : 'https://lichess.org/game/export/' + g.id) })) }, h('td', g.white.name), h('td.n', g.white.rating), h('td', g.black.name), h('td.n', g.black.rating), h('td', { white: '1-0', black: '0-1' }[g.winner] || '½-½'), h('td.n', g.year))))) : '')
      } catch (e) { if (my === stamp) b.replaceChildren(empty('cloud', 'The book cannot be read', e.message, btn('Try Again', draw))) }
    }
    return { update: draw, close() { stamp++; seen = null } }
  },

  Reference(X, el) {
    const b = h('div', { style: 'overflow:auto;max-height:46%;padding:8px 14px;flex:none' }), bar = h('div.bar.pad'), foot = h('div.col.grow', { style: 'border-top:1px solid var(--line)' }); el.append(bar, b, foot); let stamp = 0, T, db, f = X.prep || {}, made = ''
    const draw = async () => {
      const my = ++stamp, fen = X.fen(); if (!db) { const l = (await A.databases()).filter(d => /cbh|pgn|chessaic/.test(d.kind)); db = pref('reference') && l.some(d => d.path === pref('reference')) ? pref('reference') : X.st.db || l[0]?.path; if (!db) return b.replaceChildren(empty('db', 'No database yet', 'Open or install a database to compare with.')); if (!l.some(d => d.path === db)) l.unshift({ path: db, name: db.split(/[\\/]/).pop() })
        bar.replaceChildren(select(l.map(d => [d.path, d.name]), db, v => { db = v; setPref('reference', v); draw() }), btn('Filter…', filter), btn('Opening Report', () => X.openReport('opening', { db }))) }
      await wait(150); if (my !== stamp) return; if (made !== db) { b.replaceChildren(h('p.dim', 'Reading the positions of this database. This is done once.')); await core('open', { db }) }
      const r = await core('reference', { db, fen, ...f }).catch(e => { if (e.message !== 'cancelled') b.replaceChildren(h('p', e.message)) }); if (my !== stamp || !r) return
      b.replaceChildren(r.moves.length ? moveTable(r.moves, m => X.play(m.u)) : h('p.dim', r.games ? 'The games end here.' : 'No game has reached this position.')); if (made !== db) { made = db; T = gameTable(db, 'reference', { sort: null, open: g => openGame(db, g, null) }); foot.replaceChildren(T.el) } T.set(r.games)
    }
    const filter = async () => { const i = (k, t, n) => field(t, h('input', { type: n ? 'number' : 'text', value: f[k] || '', oninput: e => f[k] = n ? +e.target.value || 0 : e.target.value.trim() })); if (await dialog('Which Games to Compare With', [i('player', 'Player'), field('Playing', select([['0', 'Either colour'], ['1', 'White'], ['2', 'Black']], String(f.color || 0), v => f.color = +v)), i('yearFrom', 'From year', 1), i('yearTo', 'To year', 1), i('eloMin', 'Rated at least', 1)], [['Cancel', null], ['All Games', () => { f = {}; return true }], ['OK', true, true]])) draw() }
    return { update: w => attempt(draw), close() { stamp++ } }
  },

  Plans(X, el) {
    const b = h('div.body'); el.append(b)
    return { async update() { const r = await core('ideas', { fen: X.fen() }), ul = (t, l) => l.length ? h('div', h('h2', t), h('ul', l.map(s => h('li', { style: 'margin:7px 0;line-height:1.5' }, fig(s))))) : null; b.replaceChildren(h('h1', 'What to play for'), ul('The position', r.general) || '', ul('White', r.white) || '', ul('Black', r.black) || '') } }
  },

  Review(X, el) {
    const b = h('div.body'); el.append(b); const draw = () => {
      const r = X.review; if (!r) return b.replaceChildren(empty('star', 'Review this game', 'The engine looks at every move and says how well both sides played.', btn('Start', X.reviewGame, true)))
      const path = X.st.main.filter(i => i), at = path.indexOf(X.node), e = at >= 0 ? r.entries[at] : null, x = X.st.header
      b.replaceChildren(graph((X.verdicts || []).map(wins), at + 1, i => X.go(i ? path[i - 1] : 0)), h('div.tiles', h('div.tile', h('b', pct(r.white)), (x.white || 'White') + ', accuracy'), h('div.tile', h('b', pct(r.black)), (x.black || 'Black') + ', accuracy')), e ? h('div.tile', { style: 'margin-bottom:14px' }, h('b', { style: 'font-size:15px' }, `${fig(X.n().s)}  ${r.kinds[e.kind]?.name ?? ''}`), e.note || '') : h('p.dim', 'Step through the game to read about each move.'),
        h('div.bar', btn('Next Key Moment', () => { const i = r.entries.findIndex((k, i) => i > at && k.key); i >= 0 ? X.go(path[i]) : toast('No more key moments.') }, true), btn('Back', X.back), btn('Next', X.next)), h('table.g', { style: 'margin-top:14px;max-width:420px' }, h('tr', h('th', ''), h('th.n', 'White'), h('th.n', 'Black')), r.kinds.map(k => h('tr', h('td', k.symbol ? h('span.sy', k.symbol + ' ') : null, k.name), h('td.n', k.white), h('td.n', k.black)))))
    }
    return { update: draw }
  },

  'Monte Carlo'(X, el) {
    const b = h('div.body'); el.append(b); let stop = null, fen, out
    const show = () => {
      const { w, d, l, n, first, lines } = out, s = n ? (w + d / 2) / n : 0, er = n ? 1.96 * Math.sqrt(Math.max(.0025, (w + d / 4) / n - s * s) / n) : 0, line = [...lines].sort((a, c) => c[1] - a[1])[0]
      b.replaceChildren(h('h1', n ? `White scores ${pct(s * 100)} ± ${pct(er * 100)}` : stop ? 'Playing the first games…' : 'Play this position out'), h('p.dim', `${num(n)} games played from this position by the engine against itself.`), n ? scoreBar({ white: w, draws: d, black: l }) : '', h('p', stop ? btn('Stop', () => { stop(); stop = null; show() }) : btn('Start Again', start, true)), n ? h('table.g', h('tr', ['First move', 'Games', 'Result for White', 'Score'].map((t, i) => h(i % 2 ? 'th.n' : 'th', t))), [...first].sort((a, c) => c[1].n - a[1].n).map(([m, t]) => h('tr.a', { onclick: () => { const k = X.legal.find(q => q.s === m); if (k) attempt(() => X.play(k.u)) } }, h('td', h('b', fig(m))), h('td.n', t.n), h('td', scoreBar({ white: t.w, draws: t.d, black: t.l })), h('td.n', pct((t.w + t.d / 2) / t.n * 100))))) : '', line?.[1] >= 3 ? h('p', h('b', 'Most common line: '), fig(line[0])) : '')
    }
    async function start() {
      fen = X.fen(); const my = fen; if (!X.legal.length) return b.replaceChildren(empty('dice', 'This position is already decided.', '')); out = { w: 0, d: 0, l: 0, n: 0, first: new Map(), lines: new Map() }; let live = true; stop = () => live = false; show()
      const n = clamp(await A.cores() - 3, 1, 8); let k = Date.now() % 1e9, drawn = 0
      await Promise.all(Array.from({ length: n }, async () => {
        const e = await Engine(null, { threads: 1, hash: 16 }); try {
          while (live && out.n < 2000) {
            const id = k++; let g = await core('playout', { k: id, fen: my }); while (live && g.result === undefined) { const v = await e.go({ fen: g.fen, ms: 30, lines: g.ply < 12 ? 4 : 1 }); if (!v) break; const sg = g.fen.split(' ')[1] === 'b' ? -1 : 1; g = await core('playout', { k: id, roll: Math.random(), lines: v.lines.filter(Boolean).map(x => ({ u: x.pv[0], cp: Math.round(x.mate != null ? Math.sign(x.mate * sg) * (10000 - Math.min(99, Math.abs(x.mate))) : x.cp * sg) })) }) }
            if (g.result === undefined) break; const t = out.first.get(g.first) || { w: 0, d: 0, l: 0, n: 0 }, r = g.result > 0 ? 'w' : g.result < 0 ? 'l' : 'd'; t[r]++; t.n++; out[r]++; out.n++; out.first.set(g.first, t); const s = [].concat(g.line).join(' '); out.lines.set(s, (out.lines.get(s) || 0) + 1); if (Date.now() - drawn > 400 && b.isConnected) { drawn = Date.now(); show() }
          } } finally { e.close() }
      })).catch(e => toast(e.message)); if (live) stop = null; if (b.isConnected) show()
    }
    return { update() { if (!fen) attempt(start) }, close() { stop?.() } }
  },

  Play(X, el) {
    const b = h('div.body'); el.append(b); const M = { white: true, skill: pref('skill', 8), e: null, plies: 0, busy: false }
    const over = () => !X.legal.length ? X.n().k ? (X.fen().split(' ')[1] === 'w') === M.white ? 'Checkmate. The engine wins.' : 'Checkmate. You win!' : 'Stalemate. The game is drawn.' : +X.fen().split(' ')[4] >= 100 ? 'Drawn by the fifty-move rule.' : null
    const draw = s => b.replaceChildren(M.e ? h('div', h('h1', s || (M.busy ? 'The engine is thinking…' : 'Your move')), h('p.dim', `You play ${M.white ? 'White' : 'Black'} against ${M.e.name}, strength ${M.skill} of 20.`), h('div.bar', btn('Hint', async () => { const v = await M.e.go({ ...X.position(), ms: 700 }); if (v?.move) X.B.set({ best: [[sqOf(v.move), sqOf(v.move.slice(2)), ARROW.b]] }, false) }), btn('Take Back', back), btn('End Game', end))) : h('div', h('h1', 'Play against the engine'), h('p.dim', 'The game starts from the position on the board.'), field('Strength', h('span.bar', h('input', { type: 'range', min: 0, max: 20, value: M.skill, 'aria-label': 'Strength', oninput: e => { M.skill = +e.target.value; e.target.nextSibling.textContent = M.skill < 4 ? 'Beginner' : M.skill < 9 ? 'Club player' : M.skill < 15 ? 'Expert' : M.skill < 20 ? 'Master' : 'Full strength' } }), h('span', 'Club player'))), h('div.bar', { style: 'margin-top:14px' }, btn('Play White', () => begin(true), true), btn('Play Black', () => begin(false), true))))
    const begin = async w => { setPref('skill', M.skill); M.white = w; M.e = await Engine(null, { skill: M.skill, threads: 1 }); M.plies = 0; X.match = M; X.B.flip(!w); X.think(); draw(); reply() }
    const reply = async () => { if (!M.e || (X.fen().split(' ')[1] === 'w') === M.white) return draw(over()); const o = over(); if (o) return draw(o); M.busy = true; draw(); const at = X.node, v = await M.e.go({ ...X.position(), ms: 700 }); M.busy = false; if (!M.e || !v?.move || X.node !== at) return; await X.play(v.move); M.plies++; draw(over()) }
    const back = async () => { if (M.busy || !M.plies) return; const k = Math.min(M.plies, (X.fen().split(' ')[1] === 'w') === M.white ? 2 : 1); for (let i = 0; i < k; i++) { const p = X.n().p; await X.edit('delete'); if (X.node !== p) await X.go(p, true); M.plies-- } draw() }
    const end = async () => { M.e?.close(); M.e = null; X.match = null; X.onMove = null; X.think(); draw() }
    return { update() { X.onMove = async m => { if (!M.e) return false; if (M.busy || (X.fen().split(' ')[1] === 'w') !== M.white) { X.B.redraw(); return true } await X.play(m.u); M.plies++; attempt(reply); return true }; draw(M.e ? over() : null) }, close: end }
  },

  Calculation(X, el) {
    const b = h('div.body'); el.append(b); let line = [], root = 0, legal = [], shown = false
    const inp = h('input', { placeholder: 'Type the next move, for example Nf3', style: 'width:100%', onkeydown: e => { if (e.key !== 'Enter') return; const w = e.target.value.trim().replace(/[+#!?]/g, ''), m = legal.find(m => m.s.replace(/[+#]/g, '') === w || m.u === w.toLowerCase()); if (!m) return toast('That move is not possible there.'); e.target.value = ''; attempt(() => add(m)) } })
    const set = async () => { const fen = line.length ? (await core('line', { fen: X.n(root).f, moves: line.map(m => m.u) })).fen : X.n(root).f; legal = await core('legal', { fen }); X.B.legal = legal; draw() }
    const add = m => { line.push(m); return set() }
    const draw = () => { b.replaceChildren(h('h1', 'Calculate without moving the pieces'), h('p.dim', 'Play or type the moves you see in your head. The board stays as it is until you show the solution.'), h('p', { style: 'font-size:16px;font-weight:600' }, numbered(X.n(root).f, line.map(m => m.s)) || '…'), inp, h('div.bar', { style: 'margin-top:12px' }, btn('One Move Back', () => { line.pop(); return set() }), btn('Show the Position', async () => { await X.play(line.map(m => m.u)); shown = true }), btn('Show the Game’s Moves', () => { let i = root, s = []; while (X.n(i).c.length && s.length < 12) { i = X.n(i).c[0]; s.push(X.n(i).s) } b.append(h('p', h('b', 'The game: '), numbered(X.n(root).f, s))) }), btn('Start Again', () => { line = []; return set() }))); inp.focus() }
    return { update() { if (line.length && !shown) return; root = X.node; line = []; shown = false; X.onMove = async m => { await add(legal.find(k => k.u === m.u) || m); X.B.redraw(); return true }; return set() }, close() { X.onMove = null; X.B.legal = X.legal } }
  }
}

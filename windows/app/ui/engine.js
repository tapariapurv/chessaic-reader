// Chess engines over UCI. Values are always from White's side.
const engineOf = new Map(); on('engine', d => engineOf.get(d.i)?.read(d.l)); on('engineEnd', d => engineOf.get(d.i)?.ended(d.why))
const wins = v => v.mate != null ? (v.mate > 0 ? 1 : 0) : v.chance ?? 1 / (1 + Math.exp(-.00368208 * (v.cp || 0)))

/** options: threads, hash, skill. go() stops what ran before; the newest question wins. */
async function Engine(id, options = {}) {
  const o = await A.engineOpen(id ?? pref('engine')); if (!o) throw new Error('No engine is installed yet. Open Engine Management to add one.')
  const waiters = [], names = new Set(), send = s => A.engineSend(o.i, s), until = (w, ms = 15000) => new Promise((y, n) => { const t = setTimeout(() => n(new Error(o.name + ' does not answer.')), ms); waiters.push([w, () => { clearTimeout(t); y() }]) })
  let run = null, wanted = null, multi = 1, c960 = false
  const E = { name: o.name, id: o.id, dead: false, onEnd: null,
    read(l) { for (const s of l) {
      const k = waiters.findIndex(w => s.startsWith(w[0])); if (k >= 0) waiters.splice(k, 1)[0][1]()
      if (s.startsWith('option name ')) names.add(s.slice(12).split(' type ')[0].toLowerCase()); else if (run && s.startsWith('info ')) info(s, run); else if (run && s.startsWith('bestmove')) finish(s.split(' ')[1])
    } },
    ended(why) { E.dead = true; engineOf.delete(o.i); if (run) { run.no(new Error(why || o.name + ' has stopped.')); run = null } E.onEnd?.() },
    set: (n, v) => names.has(n.toLowerCase()) && send(`setoption name ${n} value ${v}`),
    /** q: {fen, moves, ms, depth, nodes, lines}; without a limit it thinks until stop(). */
    go: (q, onInfo) => new Promise((ok, no) => { wanted?.ok(null); wanted = { q, onInfo, ok, no }; run ? send('stop') : start() }),
    stop() { wanted?.ok(null); wanted = null; if (run) send('stop') }, close() { E.dead = true; engineOf.delete(o.i); run?.ok(null); run = null; A.engineClose(o.i) } }
  engineOf.set(o.i, E)
  async function start() {
    const j = run = wanted; wanted = null; const { q } = j; j.lines = []; j.black = q.fen.split(' ')[1] === 'b' !== !!((q.moves || []).length % 2)
    const odd = /[A-HJ-Pa-hj-p]/.test((q.fen.split(' ')[2] || '').replace(/[KQkq-]/g, '')); if (odd !== c960) E.set('UCI_Chess960', c960 = odd)
    if ((q.lines || 1) !== multi) E.set('MultiPV', multi = q.lines || 1)
    send(`position fen ${q.fen}${q.moves?.length ? ' moves ' + q.moves.join(' ') : ''}`); send(q.ms ? 'go movetime ' + q.ms : q.depth ? 'go depth ' + q.depth : q.nodes ? 'go nodes ' + q.nodes : 'go infinite'); if (wanted) send('stop')
  }
  function info(s, j) {
    const p = s.split(' '), v = k => { const i = p.indexOf(k); return i < 0 ? null : p[i + 1] }, i = p.indexOf('score'); if (i < 0 || p.includes('lowerbound') || p.includes('upperbound')) return
    const sign = j.black ? -1 : 1, n = +p[i + 2], at = p.indexOf('pv'), l = { depth: +v('depth') || 0, pv: at < 0 ? [] : p.slice(at + 1), nps: +v('nps') || 0, nodes: +v('nodes') || 0 }
    if (p[i + 1] === 'mate') { l.mate = n * sign; if (!n) l.over = true } else l.cp = n * sign
    j.lines[(+v('multipv') || 1) - 1] = l; j.onInfo?.(j.lines.filter(Boolean))
  }
  function finish(best) { const j = run; run = null; const l = j.lines.filter(Boolean), t = l[0] || {}, none = !best || best === '(none)' || best === '0000'; j.ok({ ...(none ? { cp: 0, mate: null, chance: t.over ? (j.black ? 1 : 0) : .5 } : { cp: t.cp ?? null, mate: t.mate ?? null }), depth: t.depth || 0, move: none ? null : best, pv: t.pv || [], lines: l, best: [] }); if (wanted) start() }
  try {
    const ok = until('uciok'); send('uci'); await ok
    E.set('Threads', options.threads ?? pref('threads', Math.max(1, await A.cores() - 2))); E.set('Hash', options.hash ?? pref('hash', 256)); if (options.skill != null) E.set('Skill Level', options.skill)
    const t = await A.tables(); if (t.parts.some(p => p.done)) E.set('SyzygyPath', t.folder)
    const r = until('readyok', 60000); send('isready'); await r
  } catch (e) { E.close(); throw e }
  return E
}
/** Judges many positions with several one-core engines side by side. step(done) → true stops. close: two lines each, and a longer second look wherever the game seems to turn. */
async function judge(fens, ms, step, close) {
  const n = clamp(Math.floor(await A.cores() / 2), 1, Math.min(6, fens.length)), out = Array(fens.length); let stop = false
  const team = await Promise.all(Array.from({ length: n }, () => Engine(null, { threads: 1, hash: 64 })))
  const look = (l, ms, from, part) => { let at = 0, done = 0; return Promise.all(team.map(async e => { while (at < l.length && !stop) { const i = l[at++], v = await e.go({ fen: fens[i], ms, lines: close ? 2 : 1 }); if (!v) return; if (!out[i] || v.depth >= out[i].depth || v.mate != null) { if (v.move) v.best = (await core('line', { fen: fens[i], moves: v.pv.slice(0, 8) })).m; if (v.lines[1]) v.second = wins(v.lines[1]); out[i] = v } if (step?.(from + part * ++done / l.length)) stop = true } })) }
  try {
    await look(fens.map((_, i) => i), ms, 0, close ? .7 : 1)
    const again = close && !stop && out.every(Boolean) ? [...new Set(out.flatMap((v, i) => i && Math.abs(wins(v) - wins(out[i - 1])) >= .05 ? [i - 1, i] : []))] : []
    if (again.length) await look(again, ms * 4, .7, .3)   // a slip has to hold up before it is called one
  } finally { team.forEach(e => e.close()) }
  if (stop) throw new Error('cancelled'); return out
}

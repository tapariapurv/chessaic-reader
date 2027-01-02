// A language model of the reader's choice: its settings, the comments it writes for the review, and the chat beside the board.
Object.assign(ICONS, { seal: 'M12 2.500l2.600 1.900 3.200 0 1 3.100 2.600 1.900-1 3.100 1 3.100-2.600 1.900-1 3.100-3.200 0L12 22l-2.600-1.900-3.200 0-1-3.100-2.600-1.900 1-3.100-1-3.100 2.600-1.900 1-3.100 3.200 0zM8.500 12.500l2.500 2.500 4.500-5', dot: 'M12 10.500a1.500 1.500 0 100 3 1.500 1.500 0 000-3zM12 11.800v.4', miss: 'M4 4l16 16M10 6.300c5-1 9 2.200 11 5.700-.700 1.200-1.600 2.400-2.800 3.400M6.500 8C5 9 3.800 10.500 3 12c2.200 3.800 6.500 7 11.500 5.500', spark: 'M12 3l2 6.500 6.500 2.500-6.500 2.500-2 6.500-2-6.500L3.500 12 10 9.500z', send: 'M12 19V5M6 11l6-6 6 6', stop: 'M7 7h10v10H7z' })
let aiNow = {}; const aiLoad = async () => aiNow = await A.ai(), aiTitle = () => aiNow.model || aiNow.name || 'The model'
on('settings', aiLoad)
const aiWaiting = new Map(); on('ai', d => aiWaiting.get(d.id)?.(d.text)); let aiLast = Math.random().toString(36).slice(2)
/** Asks the model. said gets the answer as far as it has come. */
function askAI(system, talk, said) { const id = aiLast += 'a'; if (said) aiWaiting.set(id, said); const p = A.aiAsk(id, system, talk).finally(() => aiWaiting.delete(id)); p.stop = () => A.aiStop(id); return p }

// ——— Comments for the review
const stopRemarks = X => { X.remarking?.job?.stop(); X.remarking = null; X.remarkProblem = null }
/** Has the model put the moves into words. The engine's own notes stay until a comment arrives, and whenever one does not hold up. */
async function remark(X) {
  stopRemarks(X); X.remarks = {}; await aiLoad(); if (!aiNow.ready || !aiNow.reviews) return
  const run = X.remarking = {}, { gid } = X.st, draw = () => X.panel?.update('remarks')
  try {
    const t = await core('tasks', { gid }), left = t.parts.map(text => ({ text, tries: 0 })); if (left.length) draw()
    while (left.length) {
      const p = left.shift(); let a
      try { run.job = askAI(t.system, [{ mine: true, text: p.text }]); a = await core('comments', { gid, answer: await run.job }) } catch (e) {
        if (X.remarking !== run || e.message === 'cancelled') return
        X.remarkProblem = e.message; draw(); if (p.tries === 3) break
        // Often the service is only busy, or counts requests by the minute.
        left.unshift({ ...p, tries: p.tries + 1 }); await new Promise(r => setTimeout(r, [4e3, 15e3, 45e3][p.tries])); if (X.remarking !== run) return; continue
      }
      if (X.remarking !== run) return
      Object.assign(X.remarks, a); X.remarkProblem = null; draw()
      // Moves the answer left out, or got wrong, are asked for once more.
      const missing = p.text.split('\n').filter(l => /^\d+: /.test(l) && !a[l.split(':')[0] - 1])
      if (missing.length && !p.again) left.push({ text: `${t.again}\n${missing.join('\n')}`, tries: 0, again: true })
    }
  } catch (e) { if (X.remarking === run && e.message !== 'cancelled') X.remarkProblem = e.message }
  if (X.remarking === run) { X.remarking = null; draw() }
}

// ——— The chat
function Assistant(X) {
  let items = [], run = null; const body = h('div.talks'), foot = h('div.write'), el = h('div.card.chat', { role: 'complementary', 'aria-label': 'Assistant' })
  const ib = (i, t, f, off) => h('button.ib', { type: 'button', title: t, 'aria-label': t, onclick: () => attempt(f), disabled: off }, icon(i)), top = h('div.top')
  const text = h('textarea', { rows: 1, placeholder: 'Ask about the game', 'aria-label': 'Ask about the game', onkeydown: e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); send() } else if (e.key === 'Escape' || (e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'j') { e.preventDefault(); X.assistant(false) } } })
  const send = () => { const q = text.value.trim(); if (!q || run) return; text.value = ''; attempt(() => ask(q)) }
  const rich = s => esc(s).replace(/\*\*(.+?)\*\*/g, '<b>$1</b>').replace(/^#+ (.+)$/gm, '<b>$1</b>').replace(/^\s*[*-] /gm, '• ')
  const settings = async () => { await aiDialog(); draw(); text.focus() }
  const say = i => i.mine ? h('div.mine', h('p', i.text), h('small', i.about)) : i.text ? h('div.said' + (i.failed ? '.bad' : ''), { html: rich(i.text) }) : h('div.dim', 'Looking at the position…')
  function draw() {
    top.replaceChildren(h('b.grow', 'Assistant'), ib('edit', 'New Chat', clear, !items.length), ib('gear', 'AI Settings', settings), ib('x', 'Close', () => X.assistant(false)))
    if (!aiNow.ready) { body.replaceChildren(empty('spark', 'Choose a model', 'Use your own key for Claude, OpenAI, Gemini and others, or a model on your own computer with Ollama or LM Studio.', btn('AI Settings…', settings, true))); return foot.hidden = true }
    const low = body.scrollHeight - body.scrollTop - body.clientHeight < 40; foot.hidden = false
    body.replaceChildren(...items.length ? items.map(say) : [h('b', { style: 'margin-top:auto' }, 'Ask about the position on the board'), ...[X.node ? 'What was the idea behind the last move?' : 'How do I start a game well?', `What is the plan for ${X.st && X.fen().split(' ')[1] === 'b' ? 'Black' : 'White'}?`, 'What other moves are there, and why?', 'Where was the game decided?'].map(q => h('button.ask', { type: 'button', onclick: () => attempt(() => ask(q)) }, q))])
    if (low) body.scrollTop = body.scrollHeight
    go.replaceChildren(icon(run ? 'stop' : 'send')); go.title = run ? 'Stop' : 'Send'; go.setAttribute('aria-label', go.title); small.textContent = aiTitle() + (aiNow.home ? ', stays on your own computers' : '')
  }
  const go = h('button.go', { type: 'button', onclick: () => run ? stop() : send() }), small = h('small'); foot.append(h('form', { onsubmit: e => e.preventDefault() }, text, go), small); el.append(top, body, foot)
  function stop() { run?.job?.stop(); run = null; items = items.filter(i => i.mine || i.text); draw() }
  function clear() { run?.job?.stop(); run = null; items = []; if (!el.hidden) draw() }
  async function ask(q) {
    const me = run = {}, { gid } = X.st, node = X.node, fen = X.fen(), past = items.filter(i => !i.failed).slice(-12).map(({ mine, text }) => ({ mine, text })), mine = { mine: true, text: q, about: '' }, a = { text: '' }
    items.push(mine, a); draw(); body.scrollTop = body.scrollHeight
    try {
      const { lines, tried } = await look(gid, node, fen, q, () => run !== me); if (run !== me) return
      const f = await core('facts', { gid, node, lines, tried }); mine.about = f.at; if (run !== me) return
      me.job = askAI(f.system, [...past, { mine: true, text: f.text + '\n\nQUESTION\n' + q }], t => { if (run === me) { a.text = t; draw() } }); a.text = await me.job
    } catch (e) { if (run !== me) return; a.text = e.message === 'cancelled' ? 'The model took too long.' : e.message; a.failed = true }
    if (run === me) { run = null; draw() }
  }
  /** The engine first: its best lines here, and what it thinks of the moves the reader asks about. */
  async function look(gid, node, fen, q, over) {
    const lines = [], tried = []; let E; try { E = await Engine() } catch { return { lines, tried } }   // without an engine the model has only the game
    try {
      const line = ({ cp, mate, depth, pv }) => ({ cp, mate, depth, pv }), v = await E.go({ fen, ms: 900, lines: 3 }); lines.push(...(v?.lines || []).map(line))
      for (const m of await core('named', { gid, node, q })) { if (over()) break; if (lines.some(l => l.pv[0] === m.u)) continue; const t = await E.go({ fen: m.fen, ms: 400 }); if (t) tried.push({ u: m.u, ...line(t) }) }
    } finally { E.close() }
    return { lines, tried }
  }
  return { el, clear, ask, draw, moved: () => { if (!el.hidden && !items.length) draw() }, get items() { return items }, async open() { await aiLoad(); draw(); text.focus() } }
}

// ——— Settings
async function aiDialog() {
  await aiLoad(); const out = h('div', { style: 'min-height:270px' }); let models = [], note = '', tested = ''
  const put = async (k, v) => { await A.set(k, v); await aiLoad() }, list = async () => { const { id } = aiNow; note = ''; models = []; if (aiNow.own || aiNow.key) try { const l = await A.aiModels(); if (id !== aiNow.id) return; models = l; await aiLoad() } catch (e) { if (id !== aiNow.id) return; note = e.message } draw() }
  const draw = () => {
    const s = aiNow, key = h('input', { type: 'password', placeholder: 'Paste your key', autocomplete: 'off', style: 'flex:1' }), keep = async v => { await A.aiKey(v); await aiLoad(); await list() }, part = (t, e) => h('div.f', h('span', t), e), line = (...l) => h('div', { style: 'display:flex;gap:8px;align-items:center;min-width:0' }, l)
    out.replaceChildren(field('Service', select(s.services, s.id, async v => { tested = ''; await put('ai', v); draw(); list() })),
      s.own ? field('Address', h('input', { value: s.url, placeholder: 'http://localhost:11434/v1', onchange: async e => { await put('ai.url.' + s.id, e.target.value.trim()); list() } })) : '',
      s.key ? part('API key', line(h('span.dim.grow', 'Kept encrypted on this PC'), btn('Remove', () => keep('')))) : part(s.own ? 'API key, if needed' : 'API key', line(key, btn('Save', () => key.value.trim() && keep(key.value)))),
      field('Model', models.length ? select([...s.model && models.includes(s.model) ? [] : [[s.model, s.model || 'Choose a model']], ...models], s.model, v => put('ai.model.' + s.id, v).then(draw)) : h('input', { value: s.model, placeholder: 'Name of the model', onchange: e => put('ai.model.' + s.id, e.target.value.trim()).then(draw) })),
      note ? h('p.small', { style: 'color:var(--red);margin:4px 0' }, note) : '',
      part('Connection', line(h('span.dim.grow', { 'aria-live': 'polite' }, tested), h('button.btn', { type: 'button', disabled: !s.ready || tested === 'Asking…', onclick: async () => { tested = 'Asking…'; draw(); try { await askAI('Answer with one word.', [{ mine: true, text: 'Say ready.' }]); tested = 'It works' } catch (e) { tested = e.message } draw() } }, 'Test'))),
      box('Write the comments in Game Review', s.reviews, v => put('ai.reviews.' + s.id, v)), s.home ? '' : h('p.dim.small', 'What you ask and the game it is about are sent to this service.'))
  }
  draw(); list(); await dialog('AI Model', out, [['Done', null, true]], { width: 520 }); await aiLoad(); window.X?.chat?.draw()
}

// Words, notation and the dialogs every window uses.
const GUIDE = 'https://tapariapurv.github.io/chessaic-reader/guides/'
const esc = s => String(s ?? '').replace(/[&<>"]/g, c => `&#${c.charCodeAt(0)};`)
const SYM = { 1: '!', 2: '?', 3: '!!', 4: '??', 5: '!?', 6: '?!', 7: '□', 8: '□', 10: '=', 11: '=', 12: '=', 13: '∞', 14: '⩲', 15: '⩱', 16: '±', 17: '∓', 18: '+−', 19: '−+', 20: '+−', 21: '−+', 22: '⨀', 23: '⨀', 26: '○', 27: '○', 32: '⟳', 33: '⟳', 36: '↑', 37: '↑', 40: '→', 41: '→', 44: '⯹', 45: '⯹', 132: '⇆', 133: '⇆', 138: '⊕', 139: '⊕', 140: '∆', 141: '∇', 142: '⌓', 143: '≤', 145: 'RR', 146: 'N' }
const SYMNAME = { 1: 'Good move', 2: 'Mistake', 3: 'Very good move', 4: 'Blunder', 5: 'Interesting move', 6: 'Dubious move', 8: 'Only move', 10: 'Equal', 13: 'Unclear', 14: 'White is slightly better', 15: 'Black is slightly better', 16: 'White is better', 17: 'Black is better', 18: 'White is winning', 19: 'Black is winning', 36: 'Initiative', 40: 'Attack', 44: 'Compensation', 132: 'Counterplay', 138: 'Time trouble', 22: 'Zugzwang', 140: 'With the idea', 142: 'Better is', 146: 'Novelty' }
const LANGS = [[0, 'English'], [1, 'German'], [2, 'French'], [3, 'Spanish'], [4, 'Italian'], [5, 'Dutch'], [6, 'Portuguese'], [12, 'Polish'], [18, 'Greek']]
const START = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1'
const fig = s => pref('figurines', true) ? s.replace(/[KQRBN]/g, c => ({ K: '♔', Q: '♕', R: '♖', B: '♗', N: '♘' })[c]) : s
const moveNo = fen => { const f = fen.split(' '); return [f[1] === 'w', (f[5] || 1) + (f[1] === 'w' ? '.' : '…')] }
const evalText = v => v.mate != null ? (v.mate < 0 ? '−#' : '#') + Math.abs(v.mate) : v.cp == null ? '' : (v.cp > 0 ? '+' : v.cp < 0 ? '−' : '') + (Math.abs(v.cp) / 100).toFixed(2)
const clock = s => `${Math.floor(s / 3600)}:${String(Math.floor(s / 60) % 60).padStart(2, '0')}:${String(Math.floor(s) % 60).padStart(2, '0')}`
const playersOf = x => x.text && x.title || [x.white, x.black].filter(Boolean).join(' – ') || 'New Game'

/** The words of a move in the chosen language, or in the first one there is. */
function wordsOf(notes, before) {
  const l = notes.filter(n => n.t === 'text' && !!n.before === before), want = +pref('language', 0); let r = l.filter(n => n.lang === want || n.lang === 7)
  if (!r.length && l.length) r = l.filter(n => n.lang === l[0].lang); return r.map(n => n.s)
}
/** The game as text. `seen`: in training only these moves are written. */
function notation(g, seen) {
  const N = g.nodes, o = []
  const notes = (i, before) => { for (const s of wordsOf(N[i].n, before)) o.push(` <span class="com">${esc(s).replace(/\n/g, '<br>')}</span> `) }
  const extras = i => { for (const n of N[i].n) {
    if (n.t === 'media') o.push(` <button class="md" data-media="${esc(n.path)}">▶ ${n.kind === 'audio' ? 'Sound' : 'Video'}</button> `)
    else if (n.t === 'link') o.push(` <button class="md" data-link="${esc(n.url)}">${esc(n.title || n.url)}</button> `)
    else if (n.t === 'quiz') o.push(` <button class="md" data-quiz="${i}">Training question</button> `)
    else if (n.t === 'eval') o.push(`<span class="dim small"> ${evalText({ cp: n.mate ? null : n.v, mate: n.mate ? n.v : null })}${n.depth ? '/' + n.depth : ''} </span>`)
    else if (n.t === 'spent' && pref('clocks')) o.push(`<span class="dim small"> ${clock(n.v)} </span>`)
  } }
  const move = (i, num) => {
    const p = N[N[i].p], had = N[i].n.some(n => n.t === 'text' && n.before); notes(i, true); const [w, t] = moveNo(p.f), sy = N[i].n.filter(n => n.t === 'sym').flatMap(n => n.v).map(v => SYM[v] || '')
    o.push(`<span class="m" data-n="${i}">${num || w || had ? t : ''}${fig(esc(N[i].s))}${sy.length ? `<span class="sy">${sy.join('')}</span>` : ''}</span> `); const k = o.length; notes(i, false); extras(i); return o.length > k
  }
  const line = (from, level, first) => {
    let i = from, num = first
    while (true) {
      let c = N[i].c; if (seen) c = c.filter(x => seen.has(x)); if (!c.length) return
      num = move(c[0], num)
      for (const v of c.slice(1)) { num = true; const r = !level; o.push(r ? '<div class="var">[ ' : `<span class="var">( `); move(v, true); line(v, level + 1, false); o.push(r ? ']</div>' : ') </span>') }
      i = c[0]
    }
  }
  notes(0, false); extras(0); line(0, 0, true)
  const x = g.header; return `<div class="hd"><b>${esc(playersOf(x))}</b> ${x.result && x.result !== '*' ? esc(x.result) : ''}<div class="dim small">${esc([x.eco, x.event, x.site, x.round && `(${x.round})`, x.date, x.annotator && `[${x.annotator}]`].filter(Boolean).join('  '))}</div></div><div class="mv">${o.join('')}${seen ? '' : ` <b>${esc(x.result && x.result !== '*' ? x.result : '')}</b>`}</div>`
}

/** Opens whatever a person chose or dropped: a database, a DVD, an installer. */
async function openPath(p, password) {
  let r; try { r = password ? { installed: await A.install(p, password) } : await A.open(p) } catch (e) {
    if (!/password/i.test(e.message)) throw e
    const w = await askText(password ? 'That password does not fit. Try again.' : 'This database is protected by a password', '', 'Password'); return w ? openPath(p, w) : null
  }
  if (r.installed) { toast(r.installed.length === 1 ? 'Installed.' : `Installed ${r.installed.length} databases.`); if (r.installed[0]) A.openWindow('list', { db: r.installed[0] }); return r }
  if (r.foreign) { if (await confirmBox('This is not a ChessBase installer', 'It is a program of its own. Run it only if you trust where it comes from.', 'Run It')) A.runForeign(r.foreign); return }
  if (r.open) A.openWindow('list', { db: r.open }); return r
}
const openAny = async () => { const p = await A.chooseFile('any'); if (p) await openPath(p) }
const installDVD = async () => { const w = await dialog('Install a DVD or a download', h('p', 'Choose the program you downloaded (.exe), or the disc or folder that holds the training. ChessAic Reader unpacks it for you; nothing else is installed.'), [['Cancel', null], ['Choose a Folder or Disc', 'dir'], ['Choose a File', 'exe', true]]); const p = w === 'dir' ? await A.chooseFolder() : w && await A.chooseFile('exe'); if (p) { toast('Installing. This can take a few minutes.'); await openPath(p) } }
async function newDatabase() { const n = await askText('New Database', '', 'Name'); if (n) A.openWindow('list', { db: await A.newDatabase(n) }) }
/** Lets a person pick one of the databases that can be written. */
async function textDialog(db, i) {
  const t = i == null ? { title: '', body: '', own: false, source: '' } : await core('text', { db, i }), title = h('input', { value: t.title, placeholder: 'Title', style: 'width:100%' }), body = h('textarea', { value: t.source, 'aria-label': 'Text', style: 'width:100%;height:320px;resize:vertical' }), kind = select([['', 'Text'], ['1', 'HTML']], t.own ? '1' : '')
  const put = (a, c) => { const s = kind.value ? c : a, [x, y] = [body.selectionStart, body.selectionEnd]; body.setRangeText(s.replace('…', body.value.slice(x, y) || '…'), x, y, 'end'); body.focus() }
  // Links: type a few letters of a video or a game and choose it
  const enc = s => encodeURIComponent(s).replace(/[()'!*~]/g, c => '%' + c.charCodeAt(0).toString(16).toUpperCase()), films = (await A.films(db)).map(f => f.split(/[\\/]/).pop()), games = await core('gameLinks', { db }).catch(() => [])
  const linker = (t, l) => { const id = 'l' + Math.random().toString(36).slice(2), e = h('input', { placeholder: t, 'aria-label': t, style: 'width:150px', oninput: () => { const x = l.find(x => x[0] === e.value); if (!x) return; e.value = ''; put(`[${x[0].replace(/[[\]]/g, '')}](${x[1]})`, `<a href="${x[2] || x[1]}">${esc(x[0])}</a>`) } }); e.setAttribute('list', id); const d = h('datalist', l.map(x => h('option', { value: x[0] }))); d.id = id; return [e, d] }
  await dialog(i == null ? 'Write a Text' : 'Edit Text', [title, h('div.bar', { style: 'margin:10px 0' }, kind, btn('Heading', () => put('# …', '<h2>…</h2>')), btn('Bold', () => put('**…**', '<b>…</b>')), btn('List', () => put('- …', '<ul><li>…</li></ul>')), linker('Link to a video…', films.map(f => [f.replace(/\.\w+$/, ''), 'video:' + enc(f), 'cblink:' + enc('tag_stream,' + f)])), linker('Link to a game…', games)), body],
    [['Cancel', null], ['Save', async () => { if (!title.value.trim()) throw new Error('Give the text a title.'); await core('textSave', { db, title: title.value.trim(), body: body.value, html: !!kind.value, ...i == null ? {} : { i } }); return true }, true]], { width: 720 })
}
async function builderDialog() {
  const r = { order: 'opening', unique: true, contents: true, sources: [] }, q = {}, mine = await A.myGames(), l = (await A.databases()).filter(d => /\.(pgn|cbh|chessaic)$/i.test(d.path)); if (!l.some(d => d.path === mine)) l.unshift({ path: mine, name: 'My Games' })
  const inp = (o, k, t, p, n) => field(t, h('input', { type: n ? 'number' : 'text', placeholder: p || '', oninput: e => o[k] = n ? +e.target.value || 0 : e.target.value.trim() })), tick = (t, on, f) => h('label.f', { style: 'cursor:pointer' }, h('span', t), h('input', { type: 'checkbox', checked: on, onchange: e => f(e.target.checked) }))
  const about = h('textarea', { placeholder: 'Shown on the cover page. # makes a heading, ** makes bold.', style: 'width:100%;height:64px', oninput: e => r.about = e.target.value })
  if (!await dialog('Database Builder', h('div', { style: 'max-height:62vh;overflow:auto;padding-right:8px' }, inp(r, 'title', 'Name', 'My Best Games'), field('Introduction', about), h('h2', 'Games from'), l.map(d => tick(d.name, false, on => r.sources = on ? [...r.sources, d.path] : r.sources.filter(p => p !== d.path))),
    h('h2', 'Only these games'), inp(q, 'white', 'Player', 'Anyone'), inp(q, 'ecoFrom', 'Opening code from', 'A00'), inp(q, 'ecoTo', 'Opening code to', 'E99'), inp(q, 'yearFrom', 'From year', '', 1), inp(q, 'yearTo', 'To year', '', 1), inp(q, 'eloMin', 'Rated at least', '', 1), inp(r, 'best', 'Keep only the strongest', 'All', 1), tick('Leave out doubles', true, v => r.unique = v),
    h('h2', 'Order'), field('Sort by', select([['opening', 'Opening'], ['date', 'Date'], ['player', 'Player'], ['rating', 'Rating'], ['', 'As found']], 'opening', v => r.order = v)), tick('Contents page with links to every game', true, v => r.contents = v)),
    [['Cancel', false], ['Build', () => { if (!r.title) throw new Error('Give the database a name.'); return true }, true]], { width: 560 })) return
  const to = await A.newDatabase(r.title); try { const n = await busy('Building the database…', 'build', () => core('build', { ...r, query: q, to })); toast(`${num(n)} games.`); A.openWindow('list', { db: to }) } catch (e) { await A.removeDatabase(to); throw e }
}
const makeDVD = async (db, name) => { const to = await busy('Making the DVD…', 'disc', () => A.makeDisc(db, name)); if (to) await dialog('The DVD is ready', h('p', 'The folder is open now. To burn it, put in an empty disc, select everything in the folder and drag it onto the disc drive. The folder “For ChessBase” holds the games for ChessBase and other programs.')) }
async function chooseDatabase(title, yes = 'Copy') {
  const l = (await A.databases()).filter(d => d.kind === 'pgn'), mine = await A.myGames(); if (!l.some(d => d.path === mine)) l.unshift({ path: mine, name: 'My Games' })
  const s = select([...l.map(d => [d.path, d.name]), ['+', 'New Database…']], mine); if (!await dialog(title, s, [['Cancel', false], [yes, true, true]])) return null
  if (s.value !== '+') return s.value; const n = await askText('New Database', '', 'Name'); return n ? A.newDatabase(n) : null
}
async function headerDialog(x) {
  const i = {}, inp = (k, t, p) => field(t, i[k] = h('input', { value: x[k] || '', placeholder: p || '' })), res = select(['1-0', '0-1', '½-½', '*'], ['1-0', '0-1', '*'].includes(x.result) ? x.result : /½|1\/2/.test(x.result || '') ? '½-½' : '*')
  if (!await dialog('Game Data', h('div', { style: 'columns:2;column-gap:28px;width:700px' }, inp('white', 'White', 'Last name, first name'), inp('black', 'Black'), inp('whiteElo', 'Elo White'), inp('blackElo', 'Elo Black'), field('Result', res), inp('eco', 'ECO'), inp('event', 'Tournament'), inp('site', 'Place'), inp('round', 'Round'), inp('date', 'Date', '2026.12.31'), inp('annotator', 'Annotator'), inp('source', 'Source'), inp('whiteTeam', 'White team'), inp('blackTeam', 'Black team')), [['Cancel', false], ['OK', true, true]])) return null
  const r = { result: res.value }; for (const k in i) r[k] = /Elo/.test(k) ? parseInt(i[k].value) || 0 : i[k].value.trim(); return r
}

/** Sets up a position by hand; resolves with a FEN or null. */
async function setupDialog(fen = START) {
  const B = Board({ small: true }); let cells, chosen = 6, f; const s = {}, pal = h('div', { style: 'display:grid;grid-template-columns:44px 44px;gap:3px' }), text = h('input', { style: 'width:100%', onchange: () => load(text.value.trim()) })
  const compose = () => { let p = ''; for (let r = 7; r >= 0; r--) { let e = 0; for (let c = 0; c < 8; c++) { const v = cells[c * 8 + r]; if (!v) { e++; continue } if (e) p += e; e = 0; const k = ' kqnbrp'[v & 7]; p += v > 8 ? k : k.toUpperCase() } if (e) p += e; if (r) p += '/' } const castle = ['K', 'Q', 'k', 'q'].filter(k => s[k].input.checked).join('') || '-', w = s.side.value; return `${p} ${w} ${castle} ${s.ep.value === '-' ? '-' : s.ep.value + (w === 'w' ? 6 : 3)} 0 ${parseInt(s.no.value) || 1}` }
  const show = () => { f = compose(); B.set({ fen: f }, false); text.value = f }
  function load(v) { const p = v.split(/\s+/); if ((p[0] || '').split('/').length !== 8) return toast('This is not a position (FEN).'); cells = readFEN(v); s.side.value = p[1] === 'b' ? 'b' : 'w'; for (const k of 'KQkq') s[k].input.checked = (p[2] || '').includes(k); s.ep.value = /^[a-h]/.test(p[3] || '') ? p[3][0] : '-'; s.no.value = p[5] || 1; show() }
  s.side = select([['w', 'White'], ['b', 'Black']], 'w', show); for (const [k, t] of [['K', 'White 0-0'], ['Q', 'White 0-0-0'], ['k', 'Black 0-0'], ['q', 'Black 0-0-0']]) s[k] = box(t, false, show); s.ep = select(['-', ...'abcdefgh'], '-', show); s.no = h('input', { type: 'number', min: 1, value: 1, onchange: show })
  const paint = () => pal.replaceChildren(...[1, 2, 5, 4, 3, 6].flatMap(k => [k, k + 8]).concat(0).map(p => h('button', { type: 'button', 'aria-label': p ? 'Piece' : 'Eraser', style: `width:44px;height:44px;border-radius:9px;display:grid;place-items:center;${chosen === p ? 'background:var(--sel)' : ''}`, onclick: () => { chosen = p; paint() } }, p ? h('span', { style: 'width:38px;height:38px', html: pieceSVG(p, pref('pieces', 'Classic')) }) : icon('trash')))); paint()
  const brd = $('.brd', B.el), at = e => { const r = brd.getBoundingClientRect(), x = Math.floor((e.clientX - r.left) / r.width * 8), y = Math.floor((e.clientY - r.top) / r.height * 8); return x < 0 || y < 0 || x > 7 || y > 7 ? -1 : B.flipped ? (7 - x) * 8 + y : x * 8 + 7 - y }
  let last = -1; const put = e => { const q = at(e); if (q < 0 || q === last) return; last = q; const v = e.buttons & 2 ? chosen ^ 8 : chosen; cells[q] = cells[q] === v && e.type === 'pointerdown' ? 0 : chosen ? v : 0; show() }
  brd.addEventListener('pointerdown', e => { last = -1; put(e) }); brd.addEventListener('pointermove', e => { if (e.buttons) put(e) }); brd.addEventListener('contextmenu', e => e.preventDefault())
  const body = h('div', { style: 'display:flex;gap:18px;width:720px' }, h('div', { style: 'width:400px;height:400px;flex:none' }, B.el), pal, h('div.col', { style: 'gap:7px' }, field('To move', s.side), s.K, s.Q, s.k, s.q, field('En passant file', s.ep), field('Move number', s.no), h('div.bar', btn('Start Position', () => load(START)), btn('Clear', () => { cells = Array(64).fill(0); for (const k of 'KQkq') s[k].input.checked = false; show() }), btn('Flip', () => B.flip())), h('small.dim', 'Click a square to place the piece, right-click for the other colour.')))
  return dialog('Position Setup', [body, h('div', { style: 'margin-top:14px' }, text)], [['Cancel', null], ['OK', async () => { const l = await core('legal', { fen: compose() }); if (!cells.includes(1) || !cells.includes(9)) throw new Error('Each side needs a king.'); void l; return compose() }, true]], { ready: () => load(fen), focus: true, width: 780 })
}

function optionsDialog(changed = () => {}) {
  const put = k => v => { setPref(k, v); if (k === 'noteSize') document.documentElement.style.setProperty('--note', v + 'px'); changed() }, sel = (t, k, l, d) => field(t, select(l, pref(k, d), put(k))), chk = (t, k, d) => h('div', { style: 'margin:7px 0' }, box(t, pref(k, d), put(k)))
  return dialog('Options', h('div', { style: 'columns:2;column-gap:34px;width:680px' }, h('h2', 'Board'), sel('Colours', 'board', Object.keys(THEMES), 'Blue'), sel('Pieces', 'pieces', Object.keys(PIECES.styles), 'Classic'), chk('Coordinates', 'coords', true), chk('Slide the pieces', 'animate', true), chk('Show where a piece can go', 'hints', true), chk('One click plays the only move to a square', 'oneClick', false), chk('Sounds', 'sounds', false),
    h('h2', { style: 'break-before:column' }, 'Text'), field('Language of comments', select(LANGS, pref('language', 0), v => put('language')(+v))), sel('Text size', 'noteSize', [[12.5, 'Small'], [14.5, 'Normal'], [16.5, 'Large'], [19, 'Very large']], 14.5), chk('Piece symbols in the moves', 'figurines', true), chk('Time used for each move', 'clocks', false), chk('Check for updates once a day', 'autoUpdate', true), h('h2', 'Appearance'), field('Look', select([['system', 'Same as Windows'], ['light', 'Light'], ['dark', 'Dark']], pref('appearance', 'system'), v => A.appearance(v)))), [['Done', null, true]], { focus: true })
}

/** A list that follows a download or another long job. */
function follow(ev, f) { let live = true; on(ev, d => live && f(d)); return () => live = false }
// An engine on another computer, and lending the one here to one's other computers
async function remoteDialog() {
  let kind = 'code'; const el = h('div', { style: 'width:520px' }), code = h('input', { placeholder: 'ws://100.101.102.103:8717#…', style: 'width:100%' }), token = h('input', { type: 'password', style: 'width:100%' }), host = h('input', { placeholder: 'anna@100.101.102.103', style: 'width:100%' }), port = h('input', { placeholder: '22', style: 'width:100%' }), command = h('input', { value: 'stockfish', style: 'width:100%' }), cores = h('input', { type: 'number', min: 1, max: 512, value: 4, style: 'width:100%' }), said = h('p.small', { role: 'status', style: 'color:var(--red,#c0392b);min-height:1.4em' })
  const row = (t, i, hint) => h('label', { style: 'display:block;margin-top:12px' }, h('div.k', t), i, hint && h('div.dim.small', hint)), draw = () => el.replaceChildren(pills(['Connection Code', 'SSH'], kind === 'ssh' ? 'SSH' : 'Connection Code', k => { kind = k === 'SSH' ? 'ssh' : 'code'; draw() }), ...kind === 'code' ? [row('Code or web address', code, 'On the other computer, open Engine Management, choose Lend This Engine, and copy the code it shows.'), row('Password, if the code has none', token)] : [row('Computer', host, 'Name and address, as you would write after “ssh”. Sign-in must work with a key, without a password.'), row('Port', port), row('Engine on that computer', command, 'The command or the full path that starts it there.'), row('Processor cores to use there', cores)], said, h('p.small', h('a', { href: '#', onclick: e => { e.preventDefault(); A.link(GUIDE + 'cloud-engines.html') } }, 'Show me how, step by step')))
  draw(); await dialog('Engine on Another Computer', el, [['Cancel'], ['Connect', async () => { said.textContent = 'Connecting…'; try { const id = await A.addRemote(kind === 'ssh' ? { kind, host: host.value.trim(), port: port.value.trim(), command: command.value.trim(), cores: +cores.value } : { kind, url: code.value.trim(), token: token.value.trim() }); setPref('engine', id); toast('Connected. This engine is now used first.') } catch (e) { said.textContent = e.message; return false } }, true]], { focus: true })
}
/** My Games on all of one's computers. */
async function cloudDialog() {
  const el = h('div', { style: 'width:540px' }); let form = false, wait = ''
  const url = h('input', { placeholder: 'https://cloud.example.com/remote.php/dav/files/anna', style: 'width:100%' }), user = h('input', { style: 'width:100%' }), word = h('input', { type: 'password', style: 'width:100%' }), row = (t, i) => h('label', { style: 'display:block;margin-top:12px' }, h('div.k', t), i)
  const use = c => attempt(async () => { wait = 'Connecting…'; draw(await A.cloud()); try { draw(await A.cloudUse(c), wait = '', form = false) } catch (e) { wait = ''; draw({ ...await A.cloud(), error: String(e.message).replace(/^.*Error: /, '') }) } })
  const draw = c => el.replaceChildren(...[
    h('p.dim', 'My Games and your repertoires stay the same on all your computers. If you change a game on two computers at once, you keep both versions.'),
    ...c.now && !wait ? [h('div.item', h('div', h('b', c.now.name), h('div.dim.small', c.at ? 'Last matched ' + new Date(c.at).toLocaleString() : 'Not matched yet')), btn('Match Now', () => attempt(async () => draw(await A.cloudNow()))), btn('Stop', () => use(null)))]
      : form ? [row('Server address (WebDAV)', url), row('User name', user), row('Password', word), h('div.bar', { style: 'margin-top:14px' }, btn('Connect', () => use({ kind: 'server', url: url.value.trim(), user: user.value.trim(), password: word.value }), true), btn('Back', () => { form = false; draw({ ...c, error: '' }) }))]
      : [...c.places.map(p => h('div.item', h('div', h('b', p.name), h('div.dim.small', p.path)), btn('Use', () => use({ kind: 'folder', ...p }), true))),
        !c.places.length && h('p', 'No cloud service was found on this computer. Install OneDrive, Google Drive or Dropbox, sign in, and open this window again.'),
        h('div.bar', { style: 'margin-top:14px' }, btn('Another Folder…', async () => { const p = await A.chooseFolder(); if (p) use({ kind: 'folder', name: p.split(/[\\/]/).pop(), path: p }) }), btn('My Own Server…', () => { form = true; draw(c) }))],
    wait && h('p', wait), c.error && h('p', { style: 'color:var(--red,#c0392b)' }, c.error),
    h('p', h('a', { href: '#', onclick: e => { e.preventDefault(); A.link(GUIDE + 'cloud-games.html') } }, 'Show me how, step by step'))].filter(Boolean))
  draw(await A.cloud()); const off = follow('cloud', async () => { if (!wait && !form) draw(await A.cloud()) })
  await dialog('My Games on All Your Computers', el, [['Done', null, true]]); off()
}
async function onlineDialog() {
  const el = h('div', { style: 'width:540px' }); let p = 0, busy = false, said = ''
  const run = f => attempt(async () => {
    busy = true; p = 0; said = ''; draw()
    try { const n = await f(); said = n ? `${num(n)} games were added.` : n === 0 ? 'You already have the newest games.' : 'Stopped. The games that had arrived are kept.' } catch (e) { said = e.message } finally { busy = false; draw() }
  })
  const link = (t, u) => h('a', { href: '#', onclick: e => { e.preventDefault(); A.link(u) } }, t)
  const draw = async () => {
    const s = await A.online(), get = (t, weeks, note) => h('div.item', h('div', h('b', t), h('div.dim.small', note)), btn('Download', () => run(() => A.onlineGet(weeks)), weeks === 52))
    el.replaceChildren(...[
      h('p.dim', 'Tournament games from all over the world, as your own database. The Reference tab, the opening reports and the search use it at once, also without the internet.'),
      s.count > 0 && h('div.item', h('div', h('b', `${num(s.count)} games`), h('div.dim.small', `${size(s.size)}, newest game ${s.newest}`)), !busy && btn('Get New Games', () => run(() => A.onlineGet()), true)),
      busy ? h('div.item', h('div', h('b', 'Adding games…'), h('div.dim.small', 'You can go on working, or stop at any time and continue later.'), h('progress', { id: 'dl-on', value: p, max: 1, style: 'width:100%' })), btn('Stop', () => A.stop('online')))
        : h('div', ...[['The last 6 months', 26, 'About 250,000 games, 170 MB'], ['The last year', 52, 'About 500,000 games, 350 MB'], ['The last 2 years', 104, 'About a million games, 700 MB']].map(x => get(...x)),
          h('div.item', h('div', h('b', 'A file you downloaded'), h('div.dim.small', 'PGN, ZIP or 7z, for example from Lumbra’s Gigabase')), h('div', { style: 'display:flex;gap:8px;flex:none' }, btn('Open the Website', () => A.link('https://lumbrasgigabase.com/en/download-area-en/')), btn('Add…', async () => { const f = await A.chooseFile('games'); if (f) run(() => A.onlineAdd(f)) })))),
      said && h('p', said),
      s.count > 0 && h('div', { style: 'margin-top:12px' }, box('Add the new games of each week by itself', s.auto, v => A.onlineAuto(v))),
      h('p.dim.small', { style: 'margin-top:14px' }, 'The games come from The Week in Chess by Mark Crowther, free for everyone. ', link('Support his work', 'https://theweekinchess.com/'), '. ', link('Show me how, step by step', GUIDE + 'online-database.html'))].filter(Boolean))
  }
  await draw(); const off = follow('download', d => { if (d.key === 'online' && d.p != null) { p = d.p; const b = document.getElementById('dl-on'); if (b) b.value = p } })
  await dialog('Online Database', el, [['Done', null, true]]); off()
}
async function lendDialog() {
  const el = h('div', { style: 'width:520px' }), draw = async on => { const l = await A.lend(on); el.replaceChildren(h('p', 'Your other computers can use the engine on this one. Only someone with the code can connect, and only to play chess moves through it.'), h('div.bar', btn(l.on ? 'Stop Lending' : 'Start Lending', () => attempt(() => draw(!l.on)), !l.on)), ...l.on ? l.codes.length ? l.codes.map(c => h('div.item', h('div', h('b', c.tailscale ? 'From anywhere, with Tailscale' : 'From your home network'), h('span.dim', c.code)), btn('Copy Code', () => { A.copy(c.code); toast('Copied. Paste it on the other computer.') }))) : [h('p.dim', 'This computer is not connected to a network.')] : [], l.on && !l.codes.some(c => c.tailscale) && h('p.dim.small', 'To reach this computer from another place, install Tailscale, which is free, on both computers.'), h('p.small', h('a', { href: '#', onclick: e => { e.preventDefault(); A.link(GUIDE + 'cloud-engines.html') } }, 'Show me how, step by step'))) }
  await draw(); await dialog('Lend This Engine', el, [['Done', null, true]])
}
async function engineDialog() {
  const el = h('div', { style: 'width:600px' }), busy = {}
  const draw = async () => { const l = await A.engines(), first = l.find(e => e.id === pref('engine') && e.program) || l.find(e => e.program); el.replaceChildren(...l.map(e => h('div.item', h('div', h('b', e.name, e === first && h('span.dim', '  used first')), h('span.dim', e.text), busy[e.id] != null && h('progress', { value: busy[e.id], max: 1, id: 'dl-' + e.id })), busy[e.id] != null ? btn('Cancel', () => A.stop('engine.' + e.id)) : e.program ? [e !== first && btn('Use First', () => { setPref('engine', e.id); draw() }), !e.builtIn && btn('Remove', async () => { await A.removeEngine(e.id); draw() })] : btn(`Install (${size(e.size)})`, async () => { busy[e.id] = 0; draw(); try { await A.installEngine(e.id); toast(e.name + ' is ready.') } finally { delete busy[e.id]; draw() } }, true)))) }
  const off = [follow('download', d => { const id = d.key.replace('engine.', ''); if (busy[id] != null) { busy[id] = d.p; const p = document.getElementById('dl-' + id); if (p) p.value = d.p } }), follow('engines', draw)]; await draw()
  const cores = await A.cores(), th = h('input', { type: 'number', min: 1, max: cores, value: pref('threads', Math.max(1, cores - 2)), onchange: () => setPref('threads', clamp(+th.value || 1, 1, cores)) }), hash = select([['64', '64 MB'], ['256', '256 MB'], ['1024', '1 GB'], ['4096', '4 GB']], String(pref('hash', 256)), v => setPref('hash', +v))
  await dialog('Engine Management', [el, h('div.bar', { style: 'margin-top:16px;gap:26px' }, h('label.k', 'Processor cores ', th), h('label.k', 'Memory ', hash))], [['Lend This Engine…', () => { lendDialog(); return false }], ['On Another Computer…', () => { remoteDialog(); return false }], ['Create UCI Engine…', async () => { const p = await A.chooseFile('exe'); if (p) { await A.addEngine(p); toast('The engine was added.') } return false }], ['Done', null, true]], { focus: true }); off.forEach(f => f())
}
async function tablesDialog() {
  const el = h('div', { style: 'width:560px' }); let now = null
  const draw = async () => { const t = await A.tables(); el.replaceChildren(h('p.dim', 'Endgame tables know the perfect result of every position with few pieces. The engine and the board use them by themselves.'), ...t.parts.map(p => h('div.item', h('div', h('b', p.name), now === p.n ? h('progress', { id: 'dl-tb', value: 0, max: 1 }) : h('span.dim', p.done ? 'Ready' : size(p.size))), now === p.n ? btn('Cancel', () => A.stop('tables')) : !p.done && btn('Download', async () => { now = p.n; draw(); try { await A.getTables(p.n); toast('The endgame tables are ready.') } finally { now = null; draw() } }, true))), h('p.dim.small.mono', { style: 'margin-top:12px' }, t.folder)) }
  const off = follow('download', d => { const p = document.getElementById('dl-tb'); if (d.key === 'tables' && p) p.value = d.p }); await draw()
  await dialog('Endgame Tables', el, [['Use Another Folder…', async () => { const p = await A.chooseFolder(); if (p) { await A.tableFolder(p); await draw() } return false }], ['Done', null, true]], { focus: true }); off()
}
async function aboutDialog() { if (await dialog('ChessAic Reader ' + await A.about(), [h('p', 'Reads ChessBase databases and trainings, analyses, and trains.'), h('p.dim', 'Free and open source. ChessBase is a trademark of ChessBase GmbH, which has nothing to do with this app.')], [['Licences', 1], ['Close', null, true]]) === 1) A.notices() }
const KEYS = [['← →', 'One move back or on'], ['↑ ↓', 'Ten moves back or on'], ['Home, End', 'Start, end'], ['*', 'Replay the game'], ['F10, Ctrl F10', 'Next, previous game'], ['Ctrl S', 'Save the game'], ['Ctrl Z, Ctrl Y', 'Undo, redo'], ['Ctrl F', 'Flip the board, or search in a list'], ['Ctrl E', 'Engine on or off'], ['T', 'Show the threat'], ['Ctrl C, Ctrl V', 'Copy or paste a game'], ['Ctrl G', 'Go to move'], ['Ctrl J', 'Assistant'], ['Delete', 'Delete the variation'], ['F11', 'Full screen'], ['Ctrl K', 'Search for any command']]
const keysDialog = () => dialog('Keyboard', h('table.g', KEYS.map(([k, t]) => h('tr', h('td', h('b', k)), h('td', t)))))
const helpMenu = [null, { t: 'Options…', i: 'gear', f: () => optionsDialog(() => dispatchEvent(new Event('look'))) }, { t: 'AI Model…', i: 'spark', f: () => aiDialog() }, { t: 'Engine Management…', i: 'chip', f: engineDialog }, { t: 'Endgame Tables…', i: 'db', f: tablesDialog }, null, { t: 'Search for a Command…', i: 'search', k: 'Ctrl K', f: () => palette() }, { t: 'Welcome Tour', i: 'star', f: () => tour() }, { t: 'Keyboard…', i: 'info', f: keysDialog }, { t: 'Check for Updates…', i: 'redo', f: () => attempt(() => A.checkUpdates()) }, { t: 'About ChessAic Reader', i: 'info', f: aboutDialog }]
/** Shows how far a long job in the core is, with a way to stop it. */
async function busy(title, op, job) {
  const p = h('progress', { max: 1 }), s = h('span.dim.small'), d = h('dialog', h('h1', title), p, h('div.end', s, h('button.btn', { type: 'button', onclick: () => { stopped = true; A.cancel(op) } }, 'Cancel'))); let stopped = false
  const off = follow('progress', e => { if (e.op === op) { p.value = e.p; s.textContent = e.s || '' } }), t = setTimeout(() => { document.body.append(d); d.showModal() }, 350); d.addEventListener('cancel', e => e.preventDefault())
  try { return await job(v => { p.value = v; return stopped }) } finally { clearTimeout(t); off(); d.remove() }
}

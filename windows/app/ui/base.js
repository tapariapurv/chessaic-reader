// Small kit: elements, icons, ribbon, menus, dialogs and a list that draws only what is in view.
const $ = (s, e = document) => e.querySelector(s), clamp = (v, a, b) => Math.min(b, Math.max(a, v)), wait = ms => new Promise(y => setTimeout(y, ms))
function h(tag, p, ...kids) {
  const [t, ...c] = tag.split('.'), e = document.createElement(t || 'div'); if (c.length) e.className = c.join(' ')
  if (p && (typeof p !== 'object' || p instanceof Node || Array.isArray(p))) { kids.unshift(p); p = null }
  for (const k in p) { const v = p[k]; if (v == null || v === false) continue; k.startsWith('on') ? e.addEventListener(k.slice(2), v) : k === 'style' ? e.style.cssText = v : k === 'html' ? e.innerHTML = v : k in e && k !== 'list' ? e[k] = v : e.setAttribute(k, v) }
  e.append(...kids.flat(9).filter(x => x != null && x !== false)); return e
}
const ICONS = { board: 'M4 4h16v16H4zM4 12h16M12 4v16', db: 'M4 6c0-4 16-4 16 0v12c0 4-16 4-16 0zM4 6c0 4 16 4 16 0M4 12c0 4 16 4 16 0', plus: 'M12 5v14M5 12h14', minus: 'M5 12h14', x: 'M6 6l12 12M18 6L6 18', save: 'M12 3v12M7 10l5 5 5-5M4 19h16', open: 'M3 19V5h6l2 3h10v11z', undo: 'M8 5L4 9l4 4M4 9h10a6 6 0 010 11h-3', redo: 'M16 5l4 4-4 4M20 9H10a6 6 0 000 11h3', cut: 'M12 4l8 16M12 4L4 20', copy: 'M9 9h11v12H9zM5 15H4V3h11v2', paste: 'M8 4h8v3H8zM6 5H4v16h16V5h-2', chip: 'M7 7h10v10H7zM10 3v4M14 3v4M10 17v4M14 17v4M3 10h4M3 14h4M17 10h4M17 14h4', search: 'M10.5 4a6.5 6.5 0 100 13 6.5 6.5 0 000-13zM15.5 15.5L21 21', user: 'M12 4a4 4 0 100 8 4 4 0 000-8zM4 21c0-8 16-8 16 0', cup: 'M7 4h10v6a5 5 0 01-10 0zM7 6H3c0 4 2 5 4 5M17 6h4c0 4-2 5-4 5M12 15v4M8 20h8', book: 'M12 6c-3-2-6-2-9-1v14c3-1 6-1 9 1 3-2 6-2 9-1V5c-3-1-6-1-9 1zM12 6v14', chart: 'M4 20V4M4 20h16M8 16v-5M12 16V7M16 16v-8', gear: 'M12 9a3 3 0 100 6 3 3 0 000-6zM12 3v3M12 18v3M3 12h3M18 12h3M5.6 5.6l2.1 2.1M16.3 16.3l2.1 2.1M5.6 18.4l2.1-2.1M16.3 7.7l2.1-2.1', flip: 'M8 4v15M4 8l4-4 4 4M16 20V5M12 16l4 4 4-4', left: 'M15 5l-7 7 7 7', right: 'M9 5l7 7-7 7', first: 'M18 5l-7 7 7 7M6 5v14', last: 'M6 5l7 7-7 7M18 5v14', play: 'M7 4l13 8-13 8z', pause: 'M8 5v14M16 5v14', list: 'M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01', info: 'M12 3a9 9 0 100 18 9 9 0 000-18zM12 11v5M12 8h.01', star: 'M12 3l2.8 5.8 6.2.9-4.5 4.4 1 6.3L12 17.5 6.500 20.4l1-6.300L3 9.700l6.200-.9z', cloud: 'M7 18a4 4 0 010-8 6 6 0 0111-1 4.500 4.500 0 010 9z', dice: 'M4 4h16v16H4zM8 8h.01M16 8h.01M12 12h.01M8 16h.01M16 16h.01', bulb: 'M9 18h6M10 21h4M8 14a6 6 0 118 0c-1 1-1 2-1 4H9c0-2 0-3-1-4z', target: 'M12 3a9 9 0 100 18 9 9 0 000-18zM12 8a4 4 0 100 8 4 4 0 000-8z', trash: 'M4 7h16M9 7V4h6v3M6 7l1 14h10l1-14', mail: 'M3 5h18v14H3zM3 6l9 7 9-7', print: 'M7 9V3h10v6M7 17H4V9h16v8h-3M7 14h10v7H7z', film: 'M3 5h18v14H3zM10 9l5 3-5 3z', edit: 'M4 20l1-5L16 4l4 4L9 19z', chat: 'M4 4h16v12H10l-5 5v-5H4z', arrow: 'M5 19L19 5M10 5h9v9', check: 'M5 13l4 4L19 7', sun: 'M12 8a4 4 0 100 8 4 4 0 000-8zM12 2v3M12 19v3M2 12h3M19 12h3', full: 'M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5', globe: 'M12 3a9 9 0 100 18 9 9 0 000-18zM3 12h18M12 3c-6 6-6 12 0 18M12 3c6 6 6 12 0 18', merge: 'M6 4v5c0 4 12 3 12 11M18 4v5c0 2-2 3-4 4M14 17l4 4 4-4', pc: 'M3 4h18v12H3zM8 20h8M12 16v4', more: 'M5 12h.01M12 12h.01M19 12h.01' }
const icon = (n, color) => { const e = document.createElement('span'); e.innerHTML = `<svg class="i" viewBox="0 0 24 24" aria-hidden="true"${color ? ` style="color:${color}"` : ''}><path d="${ICONS[n] || ICONS.info}"/></svg>`; return e.firstChild }
const HUE = { b: '#2f6fd0', g: '#2f9e5b', o: '#c97a16', r: '#cf4a3c', p: '#7a58c8', t: '#138a93', y: '#a68a12' }

const listeners = {}; api.on((n, d) => (listeners[n] || []).forEach(f => f(d)))
const on = (n, f) => (listeners[n] ??= []).push(f)
/** A.name(…) asks the main process; core(op, fields) asks the chess core. */
const A = new Proxy({}, { get: (_, n) => async (...a) => { const r = await api.call(n, ...a); if (r.error !== undefined) throw new Error(r.error); return r.ok } })
const core = async (op, f) => { const r = await A.core({ op, ...f }); if (r && Array.isArray(r.nodes)) for (const n of r.nodes) n.n ??= []; return r }
for (const f of ['append', 'replaceChildren']) { const was = Element.prototype[f]; Element.prototype[f] = function (...k) { return was.apply(this, k.filter(x => x != null && x !== false)) } }   // so `x && el` can be a child
let settings = {}
const pref = (k, d) => settings[k] ?? d, setPref = (k, v) => { settings[k] = v; A.set(k, v) }
/** Runs something a person asked for: what goes wrong is shown, a cancelled run is not. */
async function attempt(f) { try { return await f() } catch (e) { if (e.message !== 'cancelled') { console.warn(e.stack || e.message); toast(e.message) } } }
function toast(s) { $('.toast')?.remove(); const t = h('div.toast', { role: 'status' }, s); document.body.append(t); setTimeout(() => t.remove(), 4200) }

let ribbonState = {}
/** tabs: {Home: () => [[title, items]]}. item: {t text, i icon, c colour, f action, on enabled, lit, big, m menu} */
function chrome(title, quick, file, tabs) {
  const app = $('#app'), head = $('#head') || app.insertBefore(h('div', { id: 'head' }), app.firstChild), s = ribbonState; s.args = [title, quick, file, tabs]; const simple = s.simple = !!pref('simple', false); s.tab = tabs[s.tab] ? s.tab : Object.keys(tabs)[0]
  const at = $('.ribbon', head)?.scrollLeft || 0
  const act = q => q.m ? e => { const r = e.currentTarget.getBoundingClientRect(); menu(r.left, r.bottom + 2, typeof q.m === 'function' ? q.m() : q.m) } : () => attempt(q.f)
  const button = q => h(q.big ? 'button.rb' : 'button.rs', { onclick: act(q), disabled: q.on === false, className: (q.big ? 'rb' : 'rs') + (q.lit ? ' on' : ''), title: q.tip || q.t }, icon(q.i, q.on === false ? null : HUE[q.c || 'b']), h('span', q.t + (q.m ? ' ▾' : '')))
  const group = ([t, l]) => { const o = []; for (const q of l) { if (q.big) o.push(button(q)); else { let s = o.at(-1); if (!s || s.className !== 'stack' || s.children.length === 3) o.push(s = h('div.stack')); s.append(button(q)) } } return h('div.grp', h('div', o), h('small', t)) }
  head.replaceChildren(h('div.title', h('div.quick', quick.map(q => h('button', { title: q.t, 'aria-label': q.t, disabled: q.on === false, onclick: () => attempt(q.f) }, icon(q.i)))), h('span', title)),
    ...simple ? [simpleBar()] : [h('div.tabs', { role: 'tablist' }, h('button', { onclick: e => { const r = e.currentTarget.getBoundingClientRect(); menu(r.left, r.bottom + 2, file()) } }, 'File'), Object.keys(tabs).map(t => h('button', { role: 'tab', className: t === s.tab && !s.fold ? 'on' : '', onclick: () => { if (t === s.tab) s.fold = !s.fold; else { s.tab = t; s.fold = false } rechrome() } }, t)), h('span.grow'), omni(), h('button', { title: 'Show only the four main things', onclick: () => setSimple(true) }, 'Simple')),
    h(s.fold ? 'div.ribbon.fold' : 'div.ribbon', tabs[s.tab]().map(group))])
  if (!simple) $('.ribbon', head).scrollLeft = at; document.title = title
}
const rechrome = title => { if (title != null) ribbonState.args[0] = title; chrome(...ribbonState.args) }

/** items: {t, i, k shortcut, f, on} or null for a line */
function menu(x, y, items) {
  const D = menu.doc || document, V = D.defaultView; $('.menu', D)?.remove()   // the menu of a pane in its own window opens there
  const m = h('div.menu', { role: 'menu' }, items.map(q => q ? h('button', { role: 'menuitem', disabled: q.on === false, onclick: () => { m.remove(); attempt(q.f) } }, q.i && icon(q.i), q.t, q.k && h('kbd', q.k)) : h('hr')))
  D.body.append(m); m.style.left = clamp(x, 4, V.innerWidth - m.offsetWidth - 6) + 'px'; m.style.top = clamp(y, 4, V.innerHeight - m.offsetHeight - 6) + 'px'
  const off = e => { if (!m.contains(e.target)) { m.remove(); V.removeEventListener('pointerdown', off, true) } }; V.addEventListener('pointerdown', off, true)
  m.addEventListener('keydown', e => { const l = [...m.querySelectorAll('button:enabled')], i = l.indexOf(D.activeElement); if (e.key === 'ArrowDown') l[(i + 1) % l.length].focus(); else if (e.key === 'ArrowUp') l.at(i - 1).focus(); else if (e.key === 'Escape') m.remove(); else return; e.preventDefault(); e.stopPropagation() })
  m.querySelector('button:enabled')?.focus({ focusVisible: false })
}
/** Shows a dialog; resolves with the pressed button's value. buttons: [text, value, main] */
function dialog(title, body, buttons = [['Close', null, true]], opt = {}) {
  return new Promise(done => {
    const d = h('dialog', { style: opt.width ? `width:${opt.width}px` : '' }, h('form', { method: 'dialog', onsubmit: e => { e.preventDefault(); const b = buttons.find(b => b[2]); if (b) finish(b[1]) } }, title && h('h1', title), body, h('div.end', buttons.map(b => h('button', { type: b[2] ? 'submit' : 'button', className: 'btn' + (b[2] ? ' go' : ''), onclick: b[2] ? null : () => finish(b[1]) }, b[0])))))
    const finish = async v => { if (typeof v === 'function') { try { v = await v() } catch (e) { return toast(e.message) } if (v === false) return } d.close(); d.remove(); done(v) }
    d.addEventListener('cancel', e => { e.preventDefault(); finish(null) }); if (menu.doc) window.focus(); document.body.append(d); d.showModal(); opt.ready?.(finish); if (!opt.focus) d.querySelector('input,textarea,select')?.focus()
  })
}
const confirmBox = (title, text, yes) => dialog(title, h('p', text), [['Cancel', false], [yes, true, true]])
async function askText(title, value = '', label = '') { const i = h('input', { value, style: 'width:100%', placeholder: label }); return await dialog(title, i, [['Cancel', false], ['OK', true, true]]) ? i.value.trim() : null }
const field = (t, e) => h('label.f', h('span', t), e)
const box = (t, on, f) => { const i = h('input', { type: 'checkbox', checked: on, onchange: () => f?.(i.checked) }); const l = h('label.k', i, t); l.input = i; return l }
const select = (l, v, f) => { const s = h('select', { onchange: () => f?.(s.value) }, l.map(x => Array.isArray(x) ? h('option', { value: x[0] }, x[1]) : h('option', x))); s.value = v; return s }
const btn = (t, f, go) => h('button', { type: 'button', className: 'btn' + (go ? ' go' : ''), onclick: () => attempt(f) }, t)
const empty = (i, title, text, b) => h('div.empty', icon(i), h('b', title), text, b && h('div', b))
const size = n => n > 1e9 ? (n / 1e9).toFixed(1) + ' GB' : n > 1e6 ? Math.round(n / 1e6) + ' MB' : Math.max(1, Math.round(n / 1e3)) + ' KB', num = n => (n || 0).toLocaleString('en-US')

const pills = (l, now, f) => h('div.row', { role: 'tablist' }, l.map(t => h('button', { role: 'tab', className: t === now ? 'on' : '', onclick: () => f(t) }, t)))
/** A divider that sizes the element before it (or after it). */
function splitter(key, el, across = true, after = false) {
  const p = across ? 'width' : 'height', s = h(across ? 'div.split' : 'div.split.h', { onpointerdown: e => { s.setPointerCapture(e.pointerId); const z = el.getBoundingClientRect()[p], a = across ? e.clientX : e.clientY; const mv = m => { const all = el.parentElement.getBoundingClientRect()[p]; el.style[p] = clamp(z + ((across ? m.clientX : m.clientY) - a) * (after ? -1 : 1), 90, all - 160) / all * 100 + '%'; dispatchEvent(new Event('resize')) }; s.onpointermove = mv; s.onpointerup = () => { s.onpointermove = null; setPref('split.' + key, el.style[p]) } } })
  if (pref('split.' + key)) el.style[p] = pref('split.' + key); el.style.flex = 'none'; return s
}

/** columns: [title, width, key, number?]; rows(from, n) → promise of rows; cell(row, column) → text or element */
function table({ columns, rows, cell, open, select: chosen, menu: context, sort, key }) {
  const R = 26, bd = h('div.bd'), hd = h('div.hd'), el = h('div.t', { tabIndex: 0 }, hd, bd); let count = 0, cur = -1, picked = new Set(), cache = new Map(), wantedAt = 0, stamp = 0
  const width = c => pref('col.' + key, {})[c[0]] || c[1]
  const head = () => hd.replaceChildren(...columns.map(c => h('div', { style: `width:${width(c)}px`, className: c[3] ? 'n' : '', onclick: () => c[2] && sort?.(c[2]), oncontextmenu: e => { e.preventDefault(); menu(e.clientX, e.clientY, [['Narrower', .75], ['Wider', 1.35]].map(([t, k]) => ({ t, f: () => { setPref('col.' + key, { ...pref('col.' + key, {}), [c[0]]: Math.round(width(c) * k) }); head(); draw(true) } }))) } }, c[0] + (T.sorted === c[2] && c[2] ? (T.desc ? ' ↓' : ' ↑') : ''))))
  async function draw(fresh) {
    if (fresh) { cache.clear(); stamp++ }
    const a = Math.max(0, Math.floor(el.scrollTop / R) - 4), n = Math.ceil(el.clientHeight / R) + 9, b = Math.min(count, a + n), my = stamp, at = ++wantedAt
    bd.style.height = count * R + 'px'
    let miss = false; for (let i = a; i < b; i++) if (!cache.has(i)) { miss = true; break }
    if (miss) { const l = await rows(a, b - a).catch(() => []); if (my !== stamp) return; l.forEach((r, i) => cache.set(a + i, r)); if (cache.size > 3000) for (const k of cache.keys()) if (k < a - 500 || k > b + 500) cache.delete(k); if (at !== wantedAt) return }
    bd.replaceChildren(...Array.from({ length: Math.max(0, b - a) }, (_, k) => { const i = a + k, r = cache.get(i); if (!r) return ''; return h('div', { className: 'r' + (picked.has(i) ? ' sel' : ''), style: `top:${i * R}px`, onpointerdown: e => { if (e.button === 2 && picked.has(i)) return; pick(i, e.shiftKey, e.ctrlKey || e.metaKey) }, ondblclick: () => open?.(r, i), oncontextmenu: e => { e.preventDefault(); context && menu(e.clientX, e.clientY, context(r, i)) } }, columns.map(c => h('div', { style: `width:${width(c)}px`, className: c[3] ? 'n' : '' }, cell(r, c)))) }).filter(Boolean))
  }
  function pick(i, range, add) { if (i < 0 || i >= count) return; if (range && cur >= 0) { picked = new Set(); for (let k = Math.min(cur, i); k <= Math.max(cur, i); k++) picked.add(k) } else { if (add) picked.has(i) ? picked.delete(i) : picked.add(i); else picked = new Set([i]); cur = i } const y = i * R; if (y < el.scrollTop) el.scrollTop = y; else if (y + R + 28 > el.scrollTop + el.clientHeight) el.scrollTop = y + R + 30 - el.clientHeight; draw().then(() => chosen?.(cache.get(i), i)) }
  el.addEventListener('scroll', () => draw()); new ResizeObserver(() => draw()).observe(el)
  let typed = '', typedAt = 0
  el.addEventListener('keydown', e => {
    const page = Math.floor(el.clientHeight / R) - 2, last = e.shiftKey ? (T.edge ?? cur) : cur, to = { ArrowDown: last + 1, ArrowUp: last - 1, PageDown: last + page, PageUp: last - page, Home: 0, End: count - 1 }[e.key]
    if (to != null) { e.preventDefault(); const t = clamp(to, 0, count - 1); T.edge = t; pick(t, e.shiftKey) } else if (e.key === 'Enter' && cur >= 0) open?.(cache.get(cur), cur)
    else if ((e.ctrlKey || e.metaKey) && e.key === 'a') { e.preventDefault(); picked = new Set(Array(count).keys()); draw() }
    else if (/^\d$/.test(e.key) && !e.ctrlKey) { typed = Date.now() - typedAt > 1200 ? e.key : typed + e.key; typedAt = Date.now(); pick(clamp(+typed - 1, 0, count - 1)) }
  })
  const T = { el, sorted: '', desc: false, set: (n, keep) => { count = n; if (!keep) { picked = new Set(); cur = -1; el.scrollTop = 0 } head(); draw(true) }, pick, get picked() { return [...picked].sort((a, b) => a - b) }, get current() { return cur }, row: i => cache.get(i), get count() { return count } }
  head(); return T
}
const scoreBar = t => { const n = t.white + t.draws + t.black; if (!n) return ''; return h('span.score', { title: `${num(t.white)} won, ${num(t.draws)} drawn, ${num(t.black)} lost for White` }, h('i.w', { style: `width:${t.white / n * 100}%` }), h('i.d', { style: `width:${t.draws / n * 100}%` }), h('i.b', { style: `width:${t.black / n * 100}%` })) }
const pct = v => (+v).toFixed(1).replace(/\.0$/, '') + '%'

async function boot() {
  const q = new URLSearchParams(location.search), kind = q.get('kind'), arg = JSON.parse(q.get('arg') || '{}')
  settings = await A.settings(); on('settings', s => settings = s); document.documentElement.style.setProperty('--note', pref('noteSize', 14.5) + 'px')
  document.addEventListener('dragover', e => e.preventDefault()); document.addEventListener('drop', e => { e.preventDefault(); const l = [...e.dataTransfer.files].map(api.pathOf).filter(Boolean); if (l.length) attempt(async () => { for (const p of l) await openPath(p) }) })
  await attempt(() => ({ database: databaseWindow, list: listWindow, board: gameWindow, report: reportWindow })[kind](arg))
}

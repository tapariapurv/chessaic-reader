// Panes that go left, right or below the board or into a window of their own, and the video recorder.
Object.assign(ICONS, { stop: 'M7 7h10v10H7z', sideL: 'M4 5h16v14H4zM10 5v14', sideR: 'M4 5h16v14H4zM14 5v14', below: 'M4 5h16v14H4zM4 13h16', out: 'M9 5H5v14h14v-4M13 5h6v6M19 5l-8 8', grip: 'M9 6v.01M15 6v.01M9 12v.01M15 12v.01M9 18v.01M15 18v.01', pin: 'M9 4h6l-1 6 3 3H7l3-3zM12 13v7', cam: 'M3 7h12v10H3zM15 11l6-3v8l-6-3' })
const PLACES = { left: ['Left of the Board', 'sideL'], right: ['Right of the Board', 'sideR'], below: ['Below the Board', 'below'], window: ['In a Window of Its Own', 'out'] }
/** panes: [{ key, title, el, bar, side, h, mini, on }]; bar is where the buttons go, mini says that it can shrink to a strip and play on. */
function Arrange(board, panes) {
  const west = h('div.col', { style: 'width:30%' }), east = h('div.col', { style: 'width:48%' }), mid = h('div.col.grow', board), sw = splitter('pane.west', west), se = splitter('pane.east', east, true, true), el = h('div.grow', { style: 'display:flex' }, west, sw, mid, se, east), snap = h('div.snap', { hidden: true })
  let only = false, top = false; const at = p => p.win ? 'window' : pref('pane.' + p.key, p.side)
  board.classList.add('grow'); document.body.append(snap)
  for (const p of panes) { p.on ??= true; p.split = splitter('pane.' + p.key, p.el, false, true); p.bar.append(p.tools = h('span.tools')) }
  const button = (i, t, f, more) => h('button.ib', { title: t, 'aria-label': t, onclick: f, ...more }, icon(i))
  const choices = p => [...Object.entries(PLACES).map(([to, [t, i]]) => ({ t, i: at(p) === to && !p.small ? 'check' : i, f: () => put(p, to) })), ...p.mini ? [null, { t: 'Minimize, Keep Playing', i: 'minus', on: !p.small, f: () => shrink(p) }] : []]
  const zone = e => { const w = innerWidth; return e.clientX < 0 || e.clientY < 0 || e.clientX > w || e.clientY > innerHeight ? 'window' : e.clientX < w * .33 ? 'left' : e.clientX > w * .6 ? 'right' : 'below' }
  function grip(p) {   // drag it to a side or out of the window, click it for the choices
    let from, drag; const b = button('grip', 'Move ' + p.title + ' (drag, or click for more)', () => { if (drag) return drag = false; const r = b.getBoundingClientRect(); menu(r.left, r.bottom + 2, choices(p)) }, {
      onpointerdown: e => { from = [e.clientX, e.clientY]; drag = false; b.setPointerCapture(e.pointerId) },
      onpointermove: e => {
        if (!from || !drag && Math.hypot(e.clientX - from[0], e.clientY - from[1]) < 6) return; drag = true
        const r = el.getBoundingClientRect(), z = zone(e); snap.hidden = z === 'window'
        Object.assign(snap.style, { left: r.left + (z === 'right' ? r.width * .55 : z === 'below' ? r.width * .3 : 0) + 'px', width: r.width * (z === 'below' ? .4 : .45) + 'px', top: r.top + (z === 'below' ? r.height * .6 : 0) + 'px', height: r.height * (z === 'below' ? .4 : 1) + 'px' })
      },
      onpointerup: e => { if (drag) attempt(() => put(p, zone(e), e)); from = null; snap.hidden = true }, onpointercancel: () => { from = null; snap.hidden = true },
    }); return b
  }
  const tools = p => p.tools.replaceChildren(...p.win ? [button('sideL', 'Snap to the Left of the Board', () => put(p, 'left')), button('sideR', 'Snap to the Right of the Board', () => put(p, 'right')), button('pin', 'Keep in Front', () => { top = !top; A.pin(top); panes.forEach(tools) }, { style: top ? 'color:var(--accent)' : '' })]
    : p.small ? [button('film', 'Show the Video', () => { p.small = false; arrange() }), button('out', PLACES.window[0], () => put(p, 'window'))] : [...p.mini ? [button('minus', 'Minimize, Keep Playing', () => shrink(p))] : [], grip(p)])
  function arrange() {
    const s = { left: [], right: [], below: [board] }
    for (const p of panes) {
      p.el.classList.toggle('mini', !!p.small); tools(p); if (p.win || !p.on || only && !p.small) continue
      const l = s[p.small ? 'below' : at(p)] || s.right, first = !l.length; if (!first && !p.small) l.push(p.split)
      p.el.style.flex = first ? '1' : 'none'; p.el.style.height = p.small ? 'auto' : first ? '' : pref('split.pane.' + p.key, p.h); l.push(p.el)
    }
    for (const [c, l] of [[west, s.left], [east, s.right], [mid, s.below]]) if (c.childNodes.length !== l.length || l.some((e, i) => e !== c.childNodes[i])) c.replaceChildren(...l)
    west.hidden = sw.hidden = !s.left.length; east.hidden = se.hidden = !s.right.length; dispatchEvent(new Event('resize'))
  }
  /** A video loads anew in another window, so it goes on where it was. */
  function carry(p, move) {
    const v = p.el.querySelector('video'), t = v?.currentTime, on = v && !v.paused, k = v?.playbackRate; move(); if (!v?.src) return
    const back = () => { v.currentTime = t; v.playbackRate = k; if (on) v.play().catch(() => { }) }; v.readyState ? back() : v.addEventListener('loadedmetadata', back, { once: true })
  }
  const shrink = p => { if (p.win) put(p, pref('pane.' + p.key, p.side)); p.small = true; arrange() }
  function put(p, to, e) {
    if (to === 'window') return p.win ? p.win.focus() : tear(p, e)
    setPref('pane.' + p.key, to); p.small = false; const w = p.win; p.win = null
    if (!w) return arrange(); if (menu.doc === w.document) menu.doc = null; carry(p, arrange); w.close(); window.focus()
  }
  function tear(p, e) {
    const r = p.el.getBoundingClientRect(), w = open('about:blank', '_blank', `width=${Math.round(Math.max(r.width, 420))},height=${Math.round(Math.max(p.small ? 320 : r.height, 240))}` + (e ? `,left=${Math.round(e.screenX - 80)},top=${Math.round(e.screenY - 20)}` : '')); if (!w) throw new Error('The window could not be opened.')
    const d = w.document, css = d.createElement('link'); for (const a of document.documentElement.attributes) d.documentElement.setAttribute(a.name, a.value)
    css.rel = 'stylesheet'; css.href = new URL('app.css', location.href).href; d.head.append(css); d.title = p.name || p.title; d.body.className = 'float'
    p.win = w; p.small = false; carry(p, () => { arrange(); p.el.style.flex = '1'; p.el.style.height = ''; d.body.append(p.el) })
    w.addEventListener('beforeunload', () => { if (p.win === w) put(p, pref('pane.' + p.key, p.side)) })
    for (const n of ['pointerdown', 'contextmenu']) w.addEventListener(n, () => menu.doc = d, true)
    w.addEventListener('keydown', k => { if (/INPUT|TEXTAREA|SELECT|VIDEO/.test(k.target.tagName) || $('.menu', d)) return; if (!document.body.dispatchEvent(new KeyboardEvent('keydown', k))) k.preventDefault() })
  }
  addEventListener('pointerdown', () => menu.doc = null, true); arrange()
  return {
    el, put: (k, to) => put(panes.find(p => p.key === k), to), show: (k, on) => { const p = panes.find(p => p.key === k); if (p.on === on) return; p.on = on; if (!on && p.win) put(p, pref('pane.' + k, p.side)); else arrange() },
    only: on => { only = on; arrange() }, name: (k, t) => { const p = panes.find(p => p.key === k); p.name = t; if (p.win) p.win.document.title = t },
    size: (right, k, height) => { east.style.width = right + '%'; setPref('split.pane.east', east.style.width); setPref('split.pane.' + k, height + '%'); arrange() },
    ribbon: () => ['Arrange', [...panes.map(p => ({ t: p.title, i: PLACES[at(p)]?.[1] || 'sideR', on: p.on, m: () => choices(p) })), { t: 'Put All Back', i: 'undo', f: () => { for (const p of panes) { put(p, p.side); setPref('split.pane.' + p.key, p.h) } for (const [c, k, w] of [[west, 'west', '30%'], [east, 'east', '48%']]) { c.style.width = w; setPref('split.pane.' + k, w) } arrange() } }]],
  }
}

/** Films the speaker and notes what the board shows at every moment. ponytail: one recording at a time in the whole app. */
async function Recorder(X, db) {
  if (X.recorder) return X.recorder()
  const view = h('video', { muted: true, autoplay: true, playsInline: true, 'aria-label': 'Camera', style: 'width:142px;height:80px;object-fit:cover;background:#000;border-radius:10px;flex:none' }), info = h('div.col', { style: 'flex:1;gap:7px' }), keys = h('div.bar'), bar = h('div.card.recbar', view, info, keys)
  const name = h('input', { placeholder: 'Title of the video', 'aria-label': 'Title of the video', style: 'width:100%;max-width:340px' }), H = X.st.header || {}; if (H.white) name.value = `${H.white} – ${H.black}`
  let stream, rec, stage = 'ready', t0 = 0, off = 0, held = 0, last, sent = [], writes, file, path, clock
  const now = () => Math.max(0, Math.round((held || performance.now()) - t0 - off)), busyNow = () => ['rec', 'pause', 'save'].includes(stage), say = s => info.replaceChildren(...[s].flat())
  X.rec = all => { if (stage !== 'rec' && stage !== 'pause') return; const whole = all === true || X.st !== last; last = X.st; sent.push(core('record', { gid: X.st.gid, node: X.node, ms: now(), whole })) }
  const quit = () => { if (busyNow()) return toast('Stop the recording first.'); stream?.getTracks().forEach(t => t.stop()); clearInterval(clock); removeEventListener('beforeunload', stay); bar.remove(); X.recorder = X.rec = null; dispatchEvent(new Event('resize')); X.ribbon() }
  const stay = e => { if (busyNow()) { e.preventDefault(); toast('Stop the recording first.') } }; X.recorder = quit
  async function connect() {
    stream?.getTracks().forEach(t => t.stop()); const cam = pref('camera', ''), mic = pref('microphone', ''), want = id => id === 'none' ? false : id ? { deviceId: { ideal: id } } : true, v = want(cam) && { ...(cam ? want(cam) : {}), width: { ideal: 1280 }, height: { ideal: 720 } }, a = want(mic)
    stream = null; for (const c of [{ video: v, audio: a }, { video: false, audio: a }, { video: v, audio: false }]) if (c.video || c.audio) try { stream = await navigator.mediaDevices.getUserMedia(c); break } catch { }
    view.srcObject = stream; const l = await navigator.mediaDevices.enumerateDevices().catch(() => []), choose = (kind, k, t) => select([['', 'Default ' + t], ...l.filter(d => d.kind === kind && d.label && d.deviceId !== 'default' && d.deviceId !== 'communications').map(d => [d.deviceId, d.label]), ['none', 'No ' + t]], pref(k, ''), v => { setPref(k, v); attempt(connect) })
    say([name, stream ? h('div.bar', choose('videoinput', 'camera', 'Camera'), choose('audioinput', 'microphone', 'Microphone')) : h('div', { style: 'color:' + HUE.r }, 'No camera or microphone can be used. Allow them for desktop apps in Windows Settings, Privacy & security.')])
  }
  async function start() {
    if (!stream) throw new Error('No camera or microphone was found.')
    const type = ['video/mp4;codecs=avc1.42E01F,mp4a.40.2', 'video/mp4;codecs=avc1.42E01F,opus', 'video/mp4', 'video/webm;codecs=vp8,opus', 'video/webm'].find(t => MediaRecorder.isTypeSupported(t)); file = await A.filmStart(db, name.value, type.includes('mp4') ? 'mp4' : 'webm')
    rec = new MediaRecorder(stream, { mimeType: type, videoBitsPerSecond: 2.5e6 }); writes = Promise.resolve(); sent = []; off = held = 0
    rec.ondataavailable = e => { if (e.data.size) writes = writes.then(async () => A.filmAdd(file, new Uint8Array(await e.data.arrayBuffer()))) }
    rec.onstart = () => { t0 = performance.now(); stage = 'rec'; sent.push(core('record', { start: 1 })); X.rec(true); draw() }
    rec.start(1000)
  }
  const pause = () => { if (stage === 'rec') { rec.pause(); held = performance.now(); stage = 'pause' } else { rec.resume(); off += performance.now() - held; held = 0; stage = 'rec' } draw() }
  async function stop() {
    const end = new Promise(f => rec.onstop = f); stage = 'save'; draw(); rec.stop(); await end
    try { await writes; await Promise.all(sent); path = await A.filmEnd(file, db); await core('recordEnd', { path }); stage = 'done' } catch (e) { stage = 'ready'; await connect(); throw e } finally { draw() }
  }
  function draw() {
    clearInterval(clock); const big = (t, i, f, c) => h('button.btn' + (c ? '.go' : ''), { style: c ? 'background:#d33b30;color:#fff' : '', onclick: () => attempt(f) }, icon(i), ' ' + t)
    if (stage === 'rec' || stage === 'pause') { const t = h('b', { style: 'font-size:19px;font-variant-numeric:tabular-nums' }), tick = () => { const s = Math.floor(now() / 1000); t.textContent = [s / 3600, s / 60 % 60, s % 60].map((x, i) => String(Math.floor(x)).padStart(i ? 2 : 1, 0)).join(':') }; tick(); clock = setInterval(tick, 250); say([h('div.bar', h('span.recdot', { className: 'recdot' + (stage === 'pause' ? ' off' : '') }), t), h('div.dim', stage === 'pause' ? 'Paused' : 'Moves, comments and arrows are recorded as you make them.')]) }
    if (stage === 'save') say(h('div.dim', 'Saving the video…')); if (stage === 'done') say([h('b', path.split(/[\\/]/).pop().replace(/\.\w+$/, '')), h('div.dim', 'Saved with ' + db.split(/[\\/]/).pop().replace(/\.\w+$/, '') + (/webm$/.test(path) ? '. This computer records WebM, which plays here but not in ChessBase.' : ''))])
    const x = button('Close', 'x', quit)
    keys.replaceChildren(...{ ready: () => [big('Record', 'cam', start, true), x], rec: () => [big('Pause', 'pause', pause), big('Stop', 'stop', stop, true)], pause: () => [big('Resume', 'play', pause), big('Stop', 'stop', stop, true)], save: () => [], done: () => [big('Play', 'play', () => A.openWindow('report', { what: 'video', path })), big('Record Another', 'cam', async () => { stage = 'ready'; name.value = ''; draw(); await connect() }), x] }[stage]())
  }
  const button = (t, i, f) => h('button.ib', { title: t, 'aria-label': t, onclick: f }, icon(i))
  addEventListener('beforeunload', stay); $('.status').before(bar); draw(); dispatchEvent(new Event('resize')); X.ribbon(); await connect()
}

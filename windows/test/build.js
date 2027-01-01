// The database builder, own texts and DVDs, through the app's own windows. Run like coach.js; SHOTS names a folder for pictures.
const fs = require('fs'), path = require('path')
module.exports = async ({ calls, openWindow, app, BrowserWindow }) => {
  const out = process.env.SHOTS, log = [], ok = (v, n) => log.push(`${v ? 'ok' : 'FAILED'} ${n}`), wait = ms => new Promise(f => setTimeout(f, ms))
  const end = () => { fs.writeFileSync(path.join(out, 'build.txt'), log.join('\n') + '\n'); app.exit() }; setTimeout(() => { log.push('FAILED time'); end() }, 55000)
  const shot = async (k, a, name) => { const had = BrowserWindow.getAllWindows(); openWindow(k, a); await wait(2200); const w = BrowserWindow.getAllWindows().find(x => !had.includes(x)); fs.writeFileSync(path.join(out, name + '.png'), (await w.webContents.capturePage()).toPNG()); return w }
  try {
    await wait(2500); const w = BrowserWindow.getAllWindows()[0], core = j => calls.core(w, j), js = (w, s) => w.webContents.executeJavaScript(s)
    const ready = await shot('report', { what: 'ready' }, 'ready')
    ok(await js(ready, "document.querySelectorAll('.ready').length") === 24, 'openings shown')
    await js(ready, "document.querySelector('.ready .btn.go').click()"); await wait(1500)
    const got = calls.databases ? (await calls.databases(w)).find(d => /\((White|Black)\)/.test(d.name)) : null; ok(got && await js(ready, "document.querySelector('.ready .btn.go').textContent") === 'Open', 'opening added')
    const to = calls.newDatabase(w, 'Built'); const n = await core({ op: 'build', title: 'Built', about: '# Hello', sources: [got.path], query: {}, order: 'opening', unique: true, contents: true, to }); ok(n > 0, 'built ' + n)
    const page = path.join(out, 'own.html'); fs.writeFileSync(page, '<title>Own page</title><h2>Hi</h2><img src="ready.png">'); await core({ op: 'textSave', db: to, file: page }); await core({ op: 'textSave', db: to, title: 'Plain', body: '**a**', html: false })
    const o = await core({ op: 'open', db: to }); ok(o.texts === 3, 'texts ' + o.texts)
    const t = await core({ op: 'text', db: to, i: 0 }), a = decodeURIComponent(t.html.match(/cblink:([^"]*)/)[1]).split(','); ok(await core({ op: 'linked', db: to, link: a }) === 1, 'link')
    const d = path.join(out, 'disc'); for (const x of ['For ChessBase', 'Texts']) fs.mkdirSync(path.join(d, x), { recursive: true }); await core({ op: 'disc', db: to, name: 'Built', to: d }); ok(['Built.pgn', 'Start.html', 'For ChessBase/Built.pgn'].every(f => fs.existsSync(path.join(d, f))) && fs.readdirSync(path.join(d, 'Texts')).length === 3, 'disc')
    const back = await calls.install(w, d); ok(back.installed.length === 1, 'installed again')
    await shot('report', { what: 'text', db: to, i: 0 }, 'cover'); const l = await shot('list', { db: to }, 'list'); ok(await js(l, "!!document.querySelector('.row, tr, .item')"), 'list')
    await js(w, "[...document.querySelectorAll('dialog[open] button')].find(b => /Skip/.test(b.textContent))?.click()"); await wait(500)
    w.show(); w.moveTop(); await js(w, `setPref('groups', { Openings: [${JSON.stringify(got.path)}] }); dispatchEvent(new KeyboardEvent('keydown', { key: 'F5' }))`); await wait(700)
    const cards = () => js(w, "[...document.querySelectorAll('.base > span')].map(e => e.textContent)"), top = await cards(); ok(top[0] === 'Openings' && !top.includes(got.name), 'folder ' + top)
    fs.writeFileSync(path.join(out, 'folders.png'), (await w.webContents.capturePage()).toPNG()); await js(w, "document.querySelector('.base').dispatchEvent(new MouseEvent('dblclick'))"); await wait(700); ok(String(await cards()) === got.name, 'inside')
    calls.newDatabase(w, 'Filed'); await js(w, "dispatchEvent(new KeyboardEvent('keydown', { key: 'F5' }))"); await wait(700); ok((await cards()).includes('Filed'), 'new one goes in')
    await js(w, "[...document.querySelectorAll('.side button')][0].click()"); await wait(700); await js(w, "[...document.querySelectorAll('button')].find(b => b.textContent.trim() === 'New Folder').click()"); await wait(400)
    await js(w, "document.querySelector('dialog[open] input').value = 'Dragged'; document.querySelector('dialog[open] .go').click()"); await wait(700); ok((await cards())[0] === 'Dragged', 'named')
    await js(w, "{ const c = [...document.querySelectorAll('.base')], d = new DataTransfer(), f = (e, t) => e.dispatchEvent(new DragEvent(t, { dataTransfer: d, bubbles: true, cancelable: true })); const b = c.find(e => e.draggable); f(b, 'dragstart'); f(c[0], 'dragover'); f(c[0], 'drop') }"); await wait(700); ok((await js(w, "pref('groups').Dragged.length")) === 1, 'dragged in')
    w.show(); w.moveTop(); js(w, 'builderDialog()').catch(() => {}); await wait(1500); ok(await js(w, "[...document.querySelectorAll('dialog[open]')].some(d => /Database Builder/.test(d.textContent))"), 'builder opens'); fs.writeFileSync(path.join(out, 'builder.png'), (await w.webContents.capturePage()).toPNG())
  } catch (e) { log.push('FAILED ' + e.stack) }
  end()
}

// Movable panes, and a recording with the board in step. Run like build.js, with --use-fake-device-for-media-stream after the app's folder.
const fs = require('fs'), path = require('path')
module.exports = async ({ calls, openWindow, app, BrowserWindow }) => {
  const out = process.env.SHOTS, log = [], ok = (v, n) => log.push(`${v ? 'ok' : 'FAILED'} ${n}`), wait = ms => new Promise(f => setTimeout(f, ms)), all = () => BrowserWindow.getAllWindows()
  const end = () => { fs.writeFileSync(path.join(out, 'panes.txt'), log.join('\n') + '\n'); app.exit() }; setTimeout(() => { log.push('FAILED time'); end() }, 55000)
  const js = (w, s) => w.webContents.executeJavaScript(s, true), pic = async (w, n) => fs.writeFileSync(path.join(out, n + '.png'), (await w.webContents.capturePage()).toPNG())
  const open = async (k, a) => { const had = all(); openWindow(k, a); await wait(2500); return all().find(x => !had.includes(x)) }
  const until = async f => { for (let i = 0; i < 60; i++) { if (await f()) return true; await wait(200) } return false }
  try {
    await wait(2500); const first = all()[0], db = await calls.myGames(first), w = await open('board', { record: db })
    ok(await until(() => js(w, "!!(document.querySelector('.recbar video')?.srcObject && document.querySelector('.recbar input'))")), 'camera shown')
    await js(w, "document.querySelector('.recbar input').value = 'Lesson (1), e4'; document.querySelector('.recbar .btn.go').click()"); ok(await until(() => js(w, "!!document.querySelector('.recdot')")), 'recording'); await wait(1500)
    await js(w, "X.play('e2e4')"); await wait(1200); await js(w, "X.play('c7c5')"); await wait(1200); await js(w, 'X.go(0)'); await wait(1200); await pic(w, 'recording')
    await js(w, "document.querySelector('.recbar .btn.go').click()"); ok(await until(() => js(w, "!document.querySelector('.recdot') && /Saved with/.test(document.querySelector('.recbar').textContent)")), 'recording saved')
    const film = (await calls.films(w, db))[0]; ok(film && fs.statSync(film).size > 20000, 'video written: ' + (film && path.extname(film))); ok(film && fs.existsSync(film.replace(/\.\w+$/, '.txt')), 'moves beside it')
    const s = await calls.core(w, { op: 'sync', path: film }).then(r => r.ok ?? r, e => String(e)); ok(JSON.stringify(s).length > 200, 'moves read back: ' + JSON.stringify(s).slice(0, 260))
    await js(w, "X.panes.put('notation', 'left')"); await wait(300); await pic(w, 'left')
    const v = await open('report', { what: 'video', path: film }); ok(await until(() => js(v, "document.querySelector('video').readyState > 1")), 'video plays here')
    await js(v, "(async () => { const e = document.querySelector('video'); e.muted = true; e.currentTime = 2.6; await e.play() })()"); await wait(400); ok(/e4/.test(await js(v, "document.querySelector('.card .body, .card .t')?.textContent || document.body.textContent")), 'notation follows'); await pic(v, 'video')
    await js(v, "document.querySelector('[title^=Minimize]').click()"); await wait(400); ok(await js(v, "!!document.querySelector('.mini video') && !document.querySelector('video').paused"), 'plays on while minimized'); await pic(v, 'minimized')
    const had = all(); await js(v, "document.querySelector('.mini [title^=\"In a Window\"]').click()"); await wait(1500); const k = all().find(x => !had.includes(x))
    ok(k && await js(k, "!!document.querySelector('video') && document.querySelector('video').readyState > 1"), 'video in its own window'); if (k) { await pic(k, 'own'); k.close(); await wait(900); ok(k.isDestroyed() && await js(v, "!!document.querySelector('video')"), 'snaps back when closed') }
  } catch (e) { log.push('FAILED ' + (e.stack || e)) } end()
}

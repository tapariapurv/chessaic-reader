// Run in the app through CHESSAIC_TEST: the review's keys and words, the language model and the chat, against a small service of its own. Needs an engine in settings.json; pictures and result.txt go to SHOTS. With MODEL=name the chat also asks that model in Ollama.
const fs = require('node:fs'), path = require('node:path'), http = require('node:http'), out = process.env.SHOTS, wait = ms => new Promise(y => setTimeout(y, ms))
const pgn = '[Event "Paris"]\n[White "Morphy, Paul"]\n[Black "Duke Karl"]\n[Date "1858.??.??"]\n[Result "1-0"]\n\n1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 4. d3 Bc5 5. O-O d6 6. Nc3 Nxe4 7. Nxe4 O-O 8. Nxc5 dxc5 9. Be3 b6 10. Nd2 Qh4 11. Nf3 Qh5 1-0'
module.exports = async ({ calls, openWindow, app, BrowserWindow }) => {
  const log = [], done = c => { fs.writeFileSync(path.join(out, 'result.txt'), [...log, c ? 'FAILED' : 'PASSED'].join('\n')); app.exit(c) }, ok = (n, v) => { log.push(`${v ? 'ok' : 'NOT OK'} ${n}`); if (!v) throw new Error(n) }
  setTimeout(() => { log.push('too slow'); done(1) }, 110000); const asked = []
  let failed = false
  const server = http.createServer((q, r) => {
    let b = ''; q.on('data', d => b += d).on('end', () => {
      if (q.url === '/v1/models') return r.end(JSON.stringify({ data: [{ id: 'tiny-chess' }, { id: 'nomic-embed' }] }))
      if (q.url === '/move/models') { r.writeHead(302, { Location: 'http://localhost:9/' }); return r.end() }
      const j = JSON.parse(b); asked.push({ key: q.headers.authorization, ...j }); const say = (...l) => { l.forEach(t => r.write('data: ' + JSON.stringify({ choices: [{ delta: { content: t } }] }) + '\n\n')); r.end('data: [DONE]\n\n') }
      const text = j.messages.at(-1).content, items = text.match(/^\d+(?=: )/gm)
      // The first request for comments fails, and the next leaves a move out: both have to be asked for again.
      if (items && !/QUESTION/.test(text)) { if (!failed) { failed = true; r.writeHead(503); return r.end('busy') }; return say(items.slice(/^Comment on every/.test(text) || items.length < 2 ? 0 : 1).map(n => `${n}: A calm move that keeps the balance.`).join('\n')) }
      if (/QUESTION/.test(j.messages.at(-1).content)) say('<think>hm</think>', 'The **knight** ', 'is <i>strong</i>.'); else say('ready')
    })
  }).listen(0, '127.0.0.1'); await new Promise(y => server.on('listening', y)); const url = `http://127.0.0.1:${server.address().port}/`
  try {
    await wait(2500); openWindow('board', { pgn }); await wait(3500); const w = BrowserWindow.getAllWindows().at(0).webContents.getURL().includes('board') ? BrowserWindow.getAllWindows()[0] : BrowserWindow.getAllWindows().find(w => w.webContents.getURL().includes('board')), j = s => w.webContents.executeJavaScript(`(async () => { ${s} })()`)
    w.setSize(1400, 860); w.show(); w.moveTop(); const shot = async n => { await wait(500); w.moveTop(); fs.writeFileSync(path.join(out, n + '.png'), (await w.webContents.capturePage()).toPNG()) }, key = (k, o = '') => j(`dispatchEvent.call(document.body, new KeyboardEvent('keydown', { key: '${k}', bubbles: true ${o} })); await wait(350)`), until = async (s, n = 60) => { for (let i = 0; i < n; i++) { if (await j('return ' + s)) return true; await wait(300) } return false }
    await j(`$('dialog')?.remove(); await A.set('ai', 'custom'); await A.set('ai.url.custom', '${url}v1'); await A.aiKey(' secret '); await aiLoad()`)
    ok('models', (await j(`return (await A.aiModels()).join()`)) === 'tiny-chess'); ok('model chosen', await j(`await aiLoad(); return aiNow.ready && aiNow.home && aiNow.key`))
    ok('key kept out of reach', !(await j(`return JSON.stringify([settings, aiNow])`)).includes('secret') && !fs.readFileSync(path.join(app.getPath('userData'), 'ai-keys.json'), 'utf8').includes('secret'))
    await j(`await A.set('ai.url.custom', '${url}move')`); ok('no redirects', /Nothing answers/.test(await j(`return A.aiModels().catch(e => e.message)`))); await j(`await A.set('ai.url.custom', 'http://example.com/v1')`); ok('https outside', /https/.test(await j(`return A.aiModels().catch(e => e.message)`))); await j(`await A.set('ai.url.custom', '${url}v1'); await aiLoad()`)
    await j(`await X.go(0); await X.reviewGame()`); ok('review', await j(`return X.review.entries.length === 22 && X.verdicts.some(v => v.second != null)`)); ok('comments asked for', await until(`!X.remarking`) && asked.some(a => !/QUESTION/.test(a.messages[1].content)) && asked[0].key === 'Bearer secret'); ok('every move has its comment', await j(`return !X.remarkProblem && X.review.entries.every((e, i) => e.kind === 9 || X.remarks[i])`)); await shot('1-summary')
    await key('ArrowRight'); ok('arrow steps in', await j(`return X.walking && X.node === X.st.main.filter(i => i)[0] && !!$('.told h3')`)); for (let i = 0; i < 3; i++) await key('ArrowRight'); ok('arrows walk', await j(`return X.node === X.st.main.filter(i => i)[3]`)); await key('ArrowLeft'); ok('and back', await j(`return X.node === X.st.main.filter(i => i)[2]`)); ok('highlight stays in the list', await j(`return getComputedStyle($('.mrow .cur')).position === 'static'`)); await shot('2-walk')
    await j(`await X.go(X.st.main.filter(i => i)[X.review.entries.findIndex(isSlip)])`); await shot('3-slip')
    await key('j', ', ctrlKey: true'); ok('chat opens', await j(`return !X.chat.el.hidden && document.activeElement.tagName === 'TEXTAREA'`)); await shot('4-chat')
    await j(`X.chat.ask('Why not Nf3 here?')`); ok('answer', await until(`X.chat.items.length === 2 && $('.said')?.innerHTML === 'The <b>knight</b> is &lt;i&gt;strong&lt;/i&gt;.'`)); ok('facts sent', /QUESTION\nWhy not Nf3/.test(asked.at(-1).messages.at(-1).content)); log.push(asked.at(-1).messages.at(-1).content)
    await j(`aiDialog(); await wait(800)`); await shot('5-settings'); await j(`$('dialog').remove()`)
    if (process.env.MODEL) { await j(`await A.set('ai', 'ollama'); await A.set('ai.model.ollama', '${process.env.MODEL}'); await aiLoad(); X.chat.clear(); X.chat.ask('What was wrong with the last move?')`); ok('Ollama', await until(`X.chat.items.at(-1).text && !$('.go[title=Stop]')`, 150)); log.push(await j(`return X.chat.items.at(-1).text`)); await shot('6-ollama') }
    await key('j', ', ctrlKey: true'); server.close(); done(0)
  } catch (e) { log.push(String(e.stack || e)); done(1) }
}

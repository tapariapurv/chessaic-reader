// Chess engines: what can be installed, and running them. The screens speak UCI through `send`.
const fs = require('node:fs'), path = require('node:path'), { spawn } = require('node:child_process')
const gh = (repo, tag, file, size, sha) => ({ url: `https://github.com/${repo}/releases/download/${tag}/${file}`, file, size, sha })
// The second download is for older processors, used when the first does not start.
const catalogue = [
  { id: 'stockfish', name: 'Stockfish 19', text: 'The strongest engine. The best choice for analysis, and the one with playing levels.', get: [
    gh('official-stockfish/Stockfish', 'sf_19', 'stockfish-windows-x86-64-universal.zip', 81431614, '3c8bf1f9ea66a09350a40df4f632288285ac206d99f33ab5842c408fc30b48a7')] },
  { id: 'reckless', name: 'Reckless 0.9.0', text: 'Among the very strongest. A good second opinion.', get: [
    gh('codedeliveryservice/Reckless', 'v0.9.0', 'reckless-windows-avx2.exe', 64664576, 'b74ead5648cfa7a7a9f51d04566cf00f56dcf90dacd1252990906223bf1891b8'),
    gh('codedeliveryservice/Reckless', 'v0.9.0', 'reckless-windows-generic.exe', 64625664, '26f4eb1382fb1b3fff5fa599545ec38a9e6375bf48df3f3038b7cb5a7e685c34')] },
  { id: 'plentychess', name: 'PlentyChess 8.0.0', text: 'A top tournament engine.', get: [
    gh('Yoshie2000/PlentyChess', 'b-v8.0.0', 'PlentyChess-8.0.0-windows-avx2.exe', 53943296, '64a3b305da9c17eab8d628f699d41149e0013ffd6d4cc10cceb5808d98a292e2'),
    gh('Yoshie2000/PlentyChess', 'b-v8.0.0', 'PlentyChess-8.0.0-windows-generic.exe', 55205376, 'a29fb8be1edb4bc961290bda03d06acc38a4ed35c2cf9ab235c7c8db0da38ad6')] },
  { id: 'viridithas', name: 'Viridithas 20', text: 'A strong engine with a style of its own.', get: [
    gh('cosmobobak/viridithas', 'v20.0.0', 'viridithas-20-win-x86-64-v3.exe', 56549376, 'c7fa86b2b46fe1c34b0ea3715ad3b4a61d3d984ec63d50b1d6b4f187332fbc51')] },
  { id: 'stormphrax', name: 'Stormphrax 8.0.0', text: 'Strong, and trained only on its own games.', get: [
    gh('Ciekce/Stormphrax', 'v8.0.0', 'stormphrax-8.0.0-avx2-bmi2.exe', 57000448, 'baf96b2a32c338f0bd3daa89f2fb6e7f6d0584e11843e52101d4b83128f8523c')] },
]
const remote = require('./remote')
const running = new Map(); let last = 0

function open(program, onLine, onEnd) {
  const id = ++last, p = spawn(program, [], { cwd: path.dirname(program), windowsHide: true, stdio: ['pipe', 'pipe', 'ignore'] })
  let rest = ''
  p.stdout.setEncoding('utf8').on('data', d => { const l = (rest + d).split(/\r?\n/); rest = l.pop(); if (l.length) onLine(id, l) })
  p.on('error', () => { running.delete(id); onEnd(id) }).on('exit', () => { running.delete(id); onEnd(id) })
  p.stdin.on('error', () => {})
  running.set(id, p)
  return id
}
/** An engine on another computer, used like one that runs here. */
function openRemote(r, onLine, onEnd) {
  const id = ++last, c = remote.connect(r, l => onLine(id, l), why => { running.delete(id); onEnd(id, why) })
  running.set(id, { kill() {}, stdin: { write: s => s === 'quit\n' ? c.close() : c.send(s.trim()) } })
  return id
}
const send = (id, s) => running.get(id)?.stdin.write(s + '\n')
function close(id) { const p = running.get(id); if (!p) return; running.delete(id); p.stdin.write('quit\n'); setTimeout(() => p.kill(), 800).unref() }
/** The engine's own name, or null when the program does not answer like one. */
function test(program, r) {
  return new Promise((done, fail) => {
    let name = r ? 'Engine' : path.basename(program, '.exe'); const end = v => { clearTimeout(t); close(id); done(v) }, t = setTimeout(() => end(null), 15000)
    const id = (r ? openRemote : open)(r || program, (_, l) => { for (const s of l) { if (s.startsWith('id name ')) name = s.slice(8); if (s.startsWith('uciok')) end(name) } }, (_, why) => { if (r && why) { clearTimeout(t); fail(new Error(why)) } else end(null) })
    send(id, 'uci')
  })
}
module.exports = { catalogue, open, openRemote, send, close, test, closeAll: () => [...running.keys()].forEach(close) }

// Engines on another computer: over SSH, over a web address, and lending this computer's engine to one's others.
const http = require('node:http'), crypto = require('node:crypto'), os = require('node:os'), path = require('node:path'), { spawn } = require('node:child_process')
const PORT = 8717, OPTIONS = /^(MultiPV|Skill Level|UCI_LimitStrength|UCI_Elo|UCI_Chess960|UCI_ShowWDL|Hash|Threads|Clear Hash|Ponder)$/i
/** The line when it may be sent to an engine elsewhere, else null: options that name files stay out, and cores are kept within `cores`. */
function clean(line, cores, exact) {
  if (/[\r\n\0]/.test(line)) return null
  const m = /^setoption name (.+?)(?: value (.*))?$/.exec(line)
  if (!m) return /^(uci|isready|ucinewgame|position|go|stop|ponderhit|quit)( |$)/.test(line) ? line : null
  if (!OPTIONS.test(m[1])) return null
  if (/^threads$/i.test(m[1])) return `setoption name Threads value ${exact ? cores : Math.max(1, Math.min(cores, parseInt(m[2]) || 1))}`
  if (/^hash$/i.test(m[1])) return `setoption name Hash value ${Math.max(1, Math.min(4096, parseInt(m[2]) || 16))}`
  return line
}
/** Addresses that never leave the home network or a private one such as Tailscale's. */
function near(host) {
  const v = host.replace(/^\[|\]$/g, '').toLowerCase(), p = v.split('.').map(Number)
  if (/^(localhost|::1|f[cd][0-9a-f]{2}:.*)$/.test(v) || /\.(local|ts\.net)$/.test(v)) return true
  if (!/^\d+(\.\d+){3}$/.test(v)) return !/[.:]/.test(v)
  return p[0] === 10 || p[0] === 127 || p[0] === 192 && p[1] === 168 || p[0] === 172 && p[1] >> 4 === 1 || p[0] === 100 && p[1] >> 6 === 1 || p[0] === 169 && p[1] === 254
}
/** "ws://host:port#token" and the like; throws what the user should read. */
function address(s) {
  let u; s = s.trim(); if (!/^\w+:\/\//.test(s)) s = 'ws://' + s; try { u = new URL(s.replace(/^http/, 'ws')) } catch { throw new Error('This is not an address. It looks like ws://100.101.102.103:8717') }
  if (!/^wss?:$/.test(u.protocol)) throw new Error('The address must begin with ws:// or wss://')
  if (u.protocol === 'ws:' && !near(u.hostname)) throw new Error('Use a wss:// address for a computer on the open internet, so nobody can listen in. Plain ws:// is for your own network and Tailscale.')
  const token = decodeURIComponent(u.hash.slice(1)); u.hash = ''; return { url: u.href, token }
}
function sshArgs(r) {
  if (!/^[\w.@:%\[\]-]+$/.test(r.host) || r.host.startsWith('-')) throw new Error('Write the computer as name@address, for example anna@100.101.102.103')
  return ['-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'ServerAliveInterval=20', '-o', 'StrictHostKeyChecking=accept-new', ...r.port ? ['-p', String(+r.port)] : [], ...r.key ? ['-i', r.key] : [], '--', r.host, r.command || 'stockfish']
}
const ssh = () => process.platform === 'win32' ? path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'OpenSSH', 'ssh.exe') : '/usr/bin/ssh'

/** Opens the engine described by `r`; answers { send, close }. onEnd gets the reason, when there is one. */
function connect(r, onLines, onEnd) {
  const cores = Math.max(1, +r.cores || (r.kind === 'ssh' ? 4 : 512)); let over = false; const end = why => { if (!over) { over = true; onEnd(why) } }
  if (r.kind === 'ssh') {
    let rest = '', err = ''; const p = spawn(ssh(), sshArgs(r), { windowsHide: true })
    p.stdout.setEncoding('utf8').on('data', d => { const l = (rest + d).split(/\r?\n/); rest = l.pop(); if (l.length) onLines(l) })
    p.stderr.setEncoding('utf8').on('data', d => { err = (err + d).slice(-500) }); p.stdin.on('error', () => {})
    p.on('error', () => end('SSH is not installed on this computer. Add “OpenSSH Client” in the optional features of Windows.')).on('close', () => end(err.trim().split(/\r?\n/).pop()))
    return { send: s => { const l = clean(s, cores, true); if (l) p.stdin.write(l + '\n') }, close: () => { over = true; p.stdin.write('quit\n'); setTimeout(() => p.kill(), 800).unref() } }
  }
  const a = address(r.url), w = new WebSocket(a.url, { headers: { Authorization: 'Bearer ' + (r.token || a.token) } }), queue = []
  w.onopen = () => { for (const l of queue.splice(0)) w.send(l) }
  w.onmessage = e => { if (typeof e.data === 'string') onLines(e.data.split(/\r?\n/).filter(Boolean)) }
  w.onerror = () => end('The other computer does not answer, or the password is wrong.'); w.onclose = () => end('The connection to the other computer has ended.')
  return { send: s => { const l = clean(s, cores, true); if (l) w.readyState === 1 ? w.send(l) : queue.push(l) }, close: () => { over = true; w.close() } }
}

// MARK: Lending this computer's engine

let server = null
const frame = (s, op = 1) => { const b = Buffer.from(s), n = b.length, h = n < 126 ? Buffer.from([128 | op, n]) : n < 65536 ? Buffer.from([128 | op, 126, n >> 8, n & 255]) : null; return h ? Buffer.concat([h, b]) : Buffer.alloc(0) }
function same(a, b) { const f = x => crypto.createHash('sha256').update(x).digest(); return crypto.timingSafeEqual(f(a), f(b)) }
/** Starts lending `program`; at most four visitors at a time, each with the token. */
function share(program, token, port = PORT) {
  stopSharing(); const guests = new Set(), cores = Math.max(1, os.availableParallelism() - 1)
  server = http.createServer((q, a) => { a.writeHead(426); a.end('ChessAic Reader engine') }); server.guests = guests
  server.on('upgrade', (q, s) => {
    const no = c => s.end(`HTTP/1.1 ${c}\r\nConnection: close\r\n\r\n`), key = q.headers['sec-websocket-key']; s.on('error', () => s.destroy())
    if (!key || !same(q.headers.authorization || '', 'Bearer ' + token)) return no('401 Unauthorized'); if (guests.size >= 4) return no('503 Busy')
    s.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${crypto.createHash('sha1').update(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64')}\r\n\r\n`); s.setNoDelay(true)
    const p = spawn(program, [], { cwd: path.dirname(program), windowsHide: true, stdio: ['pipe', 'pipe', 'ignore'] }); guests.add(s); let rest = '', buf = Buffer.alloc(0)
    const done = () => { guests.delete(s); s.destroy(); p.kill() }; p.on('error', done).on('exit', done); p.stdin.on('error', () => {}); s.on('close', done)
    p.stdout.setEncoding('utf8').on('data', d => { const l = (rest + d).split(/\r?\n/); rest = l.pop(); for (const x of l) if (x) s.write(frame(x)) })
    s.on('data', d => {
      buf = Buffer.concat([buf, d])
      while (buf.length >= 6) {
        const op = buf[0] & 15; let n = buf[1] & 127, at = 2; if (!(buf[0] & 128) || !(buf[1] & 128) || n === 127) return done()
        if (n === 126) { if (buf.length < 8) return; n = buf.readUInt16BE(2); at = 4 } if (buf.length < at + 4 + n) return
        const mask = buf.subarray(at, at + 4), t = Buffer.from(buf.subarray(at + 4, at + 4 + n)); for (let i = 0; i < n; i++) t[i] ^= mask[i & 3]; buf = buf.subarray(at + 4 + n)
        if (op === 8) return done(); if (op === 9) s.write(frame(t, 10)); if (op === 1) for (const x of t.toString().split(/\r?\n/)) { const l = clean(x, cores); if (l) p.stdin.write(l + '\n') }
      }
    })
  })
  return new Promise((y, n) => server.once('error', e => { server = null; n(new Error(e.code === 'EADDRINUSE' ? 'Another program already uses this connection. Restart the computer and try again.' : e.message)) }).listen(port, () => y()))
}
function stopSharing() { if (!server) return; for (const s of server.guests) s.destroy(); server.close(); server = null }
/** Where this computer can be reached, the Tailscale address first. */
const addresses = () => Object.values(os.networkInterfaces()).flat().filter(i => i.family === 'IPv4' && !i.internal && near(i.address) && !i.address.startsWith('169.')).map(i => ({ ip: i.address, tailscale: /^100\./.test(i.address) })).sort((a, b) => b.tailscale - a.tailscale)
module.exports = { clean, near, address, sshArgs, connect, share, stopSharing, addresses, PORT, sharing: () => !!server }

if (require.main === module) (async () => {     // node remote.js <engine>: a round trip over this computer's own network
  const ok = require('node:assert')
  ok.equal(clean('setoption name Debug Log File value /x', 4), null); ok.equal(clean('setoption name SyzygyPath value /x', 4), null); ok.equal(clean('go\nquit', 4), null); ok.equal(clean('bench', 4), null)
  ok.equal(clean('setoption name Threads value 64', 4), 'setoption name Threads value 4'); ok.equal(clean('setoption name MultiPV value 3', 4), 'setoption name MultiPV value 3')
  for (const h of ['100.64.0.1', '192.168.1.5', 'pc.local', 'mac.tail1.ts.net', 'localhost']) ok(near(h), h); for (const h of ['100.128.0.1', '8.8.8.8', 'example.com', '172.32.0.1']) ok(!near(h), h)
  ok.throws(() => address('ws://example.com')); ok.throws(() => sshArgs({ host: '-oProxyCommand=x' })); ok.deepEqual(address('100.64.0.1:8717#abc'), { url: 'ws://100.64.0.1:8717/', token: 'abc' })
  await share(process.argv[2], 'secret', 8799)
  const go = token => new Promise(y => { const c = connect({ url: 'ws://127.0.0.1:8799', token, cores: 1 }, l => { for (const x of l) if (x.startsWith('bestmove')) { c.close(); y(x) } }, y); c.send('uci'); c.send('position startpos'); c.send('go depth 8') })
  ok.match(await go('secret'), /^bestmove/); ok.match(await go('wrong'), /password/); stopSharing(); console.log('remote ok'); process.exit()
})()

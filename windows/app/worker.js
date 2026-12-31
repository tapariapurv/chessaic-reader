// Runs the chess core (WebAssembly) on a thread of its own.
const { parentPort, workerData, threadId } = require('node:worker_threads')
const { WASI } = require('node:wasi'), fs = require('node:fs'), path = require('node:path')

const stop = new Int32Array(workerData.stop)   // requests up to this number are cancelled
let core, job = 0, last = 0

function preopens() {
  if (process.platform !== 'win32') return { '/': '/' }
  const p = {}
  for (const c of 'ABCDEFGHIJKLMNOPQRSTUVWXYZ') if (c > 'B' && fs.existsSync(c + ':\\')) p['/' + c] = c + ':\\'
  return p
}
/** The core knows /C/Users/…, Windows knows C:\Users\… */
const win = process.platform === 'win32'
const inward = s => win && /^[A-Za-z]:[\\/]/.test(s) ? '/' + s[0].toUpperCase() + s.slice(2).replace(/\\/g, '/') : s
const outward = s => win && /^\/[A-Z]\//.test(s) ? s[1] + ':' + s.slice(2).replace(/\//g, '\\') : s
const PATHS = ['db', 'to', 'from', 'path', 'repertoire'], OUT = ['db', 'path']

async function start() {
  const wasi = new WASI({ version: 'preview1', preopens: preopens(), env: { TMPDIR: inward(require('node:os').tmpdir()), CHESSAIC_CACHE: inward(workerData.cache) }, returnOnExit: true })
  const host = { progress(done, what, n) {
    const now = Date.now()
    if (done >= 0 && now - last > 100) { last = now; parentPort.postMessage({ job, progress: done, what: Buffer.from(core.memory.buffer, what, n).toString() }) }
    return job > Atomics.load(stop, 0) ? 1 : 0
  } }
  const instance = await WebAssembly.instantiate(await WebAssembly.compile(fs.readFileSync(path.join(__dirname, 'core.wasm'))), { ...wasi.getImportObject(), host })
  core = instance.exports
  wasi.initialize(instance)
  call({ op: 'openings', path: workerData.openings })
}
function call(j) {
  j = { ...j }; if ((j.op === 'book' || j.do === 'review') && !j.path) j.path = path.join(path.dirname(workerData.openings), 'book.bin')   // the built-in one
  for (const k of PATHS) if (typeof j[k] === 'string') j[k] = inward(j[k])
  const b = Buffer.from(JSON.stringify(j)), p = core.cb_alloc(b.length)
  new Uint8Array(core.memory.buffer, p, b.length).set(b)
  const r = core.cb_call(p, b.length), n = new DataView(core.memory.buffer).getUint32(r, true)
  const a = JSON.parse(Buffer.from(core.memory.buffer, r + 4, n).toString())
  core.cb_free(r)
  if (win && a.ok) {
    if (typeof a.ok === 'string') a.ok = outward(a.ok)
    else if (j.op === 'install') a.ok = a.ok.map(outward)
    else for (const k of OUT) if (typeof a.ok[k] === 'string') a.ok[k] = outward(a.ok[k])
  }
  return a
}
const ready = start()
parentPort.on('message', async m => {
  try {
    await ready
    job = m.job
    parentPort.postMessage({ job, ...(job <= Atomics.load(stop, 0) ? { cancelled: true } : call(m.j)) })
  } catch (e) { parentPort.postMessage({ job: m.job, error: String(e.message || e), dead: true }) }
})

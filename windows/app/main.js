const { safeStorage, app, BrowserWindow, ipcMain, dialog, shell, protocol, net, Menu, clipboard, nativeTheme } = require('electron')
const { Worker } = require('node:worker_threads'), { spawn } = require('node:child_process')
const fs = require('node:fs'), fsp = fs.promises, path = require('node:path'), crypto = require('node:crypto')
const { Readable } = require('node:stream'), engines = require('./engines'), remote = require('./remote')

if (process.env.CHESSAIC_DATA) app.setPath('userData', process.env.CHESSAIC_DATA)   // for tests
else if (!app.requestSingleInstanceLock()) app.exit()
const res = app.isPackaged ? process.resourcesPath : path.join(__dirname, '..', '..', 'Resources')
const bundled = app.isPackaged ? process.resourcesPath : path.join(__dirname, '..', 'bundle')
const data = (...p) => path.join(app.getPath('userData'), ...p), library = (...p) => process.windowsStore ? path.join(app.getPath('home'), 'ChessAic Reader', ...p) : data('Library', ...p)   // Windows deletes the AppData of a Store app with the app, and the games must stay
const exists = p => fs.existsSync(p), ext = p => path.extname(p).slice(1).toLowerCase(), stem = p => path.basename(p, path.extname(p))
const fail = s => { throw new Error(s) }

// MARK: Settings

let settings = {}
try { settings = JSON.parse(fs.readFileSync(data('settings.json'), 'utf8')) } catch {}
function set(k, v) { settings[k] = v; writeSafely(data('settings.json'), JSON.stringify(settings, null, 1)); tell('settings', settings) }
function writeSafely(p, s) { fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p + '.new', s); fs.renameSync(p + '.new', p) }

// MARK: The core, on two threads: one answers the boards at once, the other does the long work

class Core {
  constructor() { this.queue = []; this.last = 0; this.start() }
  start() {
    this.stop = new Int32Array(new SharedArrayBuffer(4)); this.now = null
    this.w = new Worker(path.join(__dirname, 'worker.js'), { workerData: { stop: this.stop.buffer, openings: path.join(res, 'openings.tsv'), cache: data('Indexes') }, stderr: true })
    this.w.on('message', m => {
      const n = this.now; if (!n || m.job !== n.job) return
      if (m.progress !== undefined) return n.onProgress?.(m.progress, m.what)
      this.now = null
      m.cancelled ? n.no(new Error('cancelled')) : m.error ? n.no(new Error(m.error)) : n.yes(m.ok)
      if (m.dead) { this.w.terminate(); this.start() }
      this.next()
    })
    this.w.on('error', e => { this.now?.no(e); this.start(); this.next() })
  }
  next() { if (!this.now && (this.now = this.queue.shift())) this.w.postMessage({ job: this.now.job, j: this.now.j }) }
  /** A new request with the same tag replaces the earlier one. */
  call(j, tag, onProgress) { if (tag) this.cancel(tag); return new Promise((yes, no) => { this.queue.push({ job: ++this.last, j, tag, onProgress, yes, no }); this.next() }) }
  cancel(tag) {
    this.queue = this.queue.filter(q => q.tag !== tag || (q.no(new Error('cancelled')), false))
    if (this.now?.tag === tag) Atomics.store(this.stop, 0, this.now.job)
  }
}
const live = new Core(), heavy = new Core()
const LONG = new Set(['fideMake', 'fideSearch', 'fideWho', 'fideName', 'similar', 'novelty', 'openingReport', 'style', 'identify', 'duplicates', 'gaps', 'install', 'export', 'reference', 'search', 'merge', 'build', 'disc'])
const WRITES = { deleteGames: 'db', rename: 'db', addPGN: 'db', textSave: 'db', build: 'to', repertoireAdd: 'db', export: 'to' }
async function core(w, j) {
  if (j.op === 'reference') j = { ...j, key: 'reference' + w.id }
  if (j.key === 'reference') return heavy.call({ ...j, key: j.key + w.id })   // the long thread found these games and keeps the list
  if (j.op === 'search') {   // a search through the moves: the long thread finds the games, the live one keeps the list
    await heavy.call({ ...j, op: 'view', key: j.key + w.id }, 'search' + w.id, (p, s) => send(w, 'progress', { op: 'search', p, s }))
    const ids = await heavy.call({ op: 'ids', db: j.db, key: j.key + w.id })
    return live.call({ ...j, op: 'view', query: {}, tab: '', pick: '', ids })
  }
  const long = LONG.has(j.op) && j.op !== 'merge' || j.op === 'groups' && /themes|endgames/.test(j.tab)
  const r = await (long ? heavy : live).call(j, long && j.op !== 'export' ? j.op + w.id : null, long ? (p, s) => send(w, 'progress', { op: j.op, p, s }) : null)
  const changed = WRITES[j.op] ? j[WRITES[j.op]] : j.op === 'save' ? r.db : null
  if (changed) { for (const c of [live, heavy]) await c.call({ op: 'close', db: changed }); tell('changed', changed); cloudSoon() }
  return r
}

// MARK: Windows

const windows = new Map()
const send = (w, name, d) => { if (!w.isDestroyed()) w.webContents.send('event', name, d) }
const tell = (name, d) => BrowserWindow.getAllWindows().forEach(w => send(w, name, d))
function openWindow(kind, arg = {}) {
  const key = kind === 'database' ? kind : kind === 'list' ? kind + arg.db : null, old = key && windows.get(key)
  if (old && !old.isDestroyed()) { old.show(); old.focus(); return }
  const size = settings['size.' + kind] || { database: [1180, 760], list: [1240, 780], board: [1360, 860], report: [1040, 800] }[kind]
  const w = new BrowserWindow({ width: size[0], height: size[1], minWidth: 760, minHeight: 520, show: false, title: 'ChessAic Reader', icon: exists(path.join(bundled, 'icon.png')) ? path.join(bundled, 'icon.png') : undefined,
    backgroundColor: nativeTheme.shouldUseDarkColors ? '#1c1d20' : '#f3f4f7', titleBarStyle: 'hidden', titleBarOverlay: overlay(),
    webPreferences: { preload: path.join(__dirname, 'preload.js'), sandbox: false, contextIsolation: true, spellcheck: false } })
  if (key) windows.set(key, w)
  w.once('ready-to-show', () => w.show())
  w.on('resized', () => { settings['size.' + kind] = w.getSize(); writeSafely(data('settings.json'), JSON.stringify(settings, null, 1)) })
  w.on('close', e => { if (w.dirty && !w.sure) { e.preventDefault(); send(w, 'closing') } })
  w.on('closed', () => { (w.engines || []).forEach(engines.close); if (key) windows.delete(key) })
  w.webContents.setWindowOpenHandler(({ url }) => { if (url === 'about:blank') return { action: 'allow', overrideBrowserWindowOptions: { title: 'ChessAic Reader', icon: path.join(bundled, 'icon.png'), minWidth: 280, minHeight: 160, autoHideMenuBar: true, backgroundColor: nativeTheme.shouldUseDarkColors ? '#1c1d20' : '#f3f4f7', webPreferences: { sandbox: false, backgroundThrottling: false } } }; if (/^https?:/.test(url)) shell.openExternal(url); return { action: 'deny' } })
  w.webContents.on('did-create-window', k => { (w.kids ??= new Set()).add(k); k.on('closed', () => w.kids.delete(k)); k.webContents.setWindowOpenHandler(() => ({ action: 'deny' })) })   // panes in windows of their own
  w.webContents.on('will-navigate', e => e.preventDefault())
  if (process.env.CHESSAIC_LOG) w.webContents.on('console-message', e => { if (e.level !== 'debug') console.log(`[${kind}]`, e.message, e.lineNumber) })
  w.loadFile(path.join(__dirname, 'ui', 'index.html'), { query: { kind, arg: JSON.stringify(arg) } })
  return w
}
const overlay = () => ({ color: '#00000000', symbolColor: nativeTheme.shouldUseDarkColors ? '#e8e9ec' : '#3a3d44', height: 40 })
nativeTheme.on('updated', () => BrowserWindow.getAllWindows().forEach(w => { try { w.setTitleBarOverlay(overlay()) } catch {} }))

// MARK: Library

const DB = ['cbh', 'pgn', 'ctg', 'chessaic']
async function walk(dir, f, depth = 6) {
  let l = []; try { l = await fsp.readdir(dir, { withFileTypes: true }) } catch { return }
  for (const e of l) { const p = path.join(dir, e.name); if (e.isDirectory()) { if (depth && !['Original videos', 'For ChessBase'].includes(e.name) && !e.name.startsWith('Installing-')) await walk(p, f, depth - 1) } else f(p) }
}
const myGames = () => library('My Games.pgn'), repertoire = black => library((black ? 'Black' : 'White') + ' Repertoire.pgn')
async function databases() {
  const l = [myGames(), repertoire(false), repertoire(true)].filter(exists), own = new Set(l)
  await walk(library(), p => { if (DB.includes(ext(p)) && !own.has(p)) l.push(p) })
  for (const p of settings.linked || []) if (exists(p) && !l.includes(p)) l.push(p)
  return l.map((p, i) => { const s = fs.statSync(p); return { path: p, name: stem(p), kind: ext(p), size: s.size, at: s.mtimeMs, folder: path.relative(library(), path.dirname(p)).split(path.sep)[0] || '', outside: !p.startsWith(library()), own: own.has(p) } })
}
const free = p => { if (!exists(p)) return p; const e = path.extname(p), b = p.slice(0, p.length - e.length); let n = 2; while (exists(`${b} ${n}${e}`)) n++; return `${b} ${n}${e}` }
const side = db => path.join(path.dirname(db), stem(db) + '.html')   // the films of a database
async function family(p) {   // all files that make up one database
  const s = stem(p).toLowerCase(), all = await fsp.readdir(path.dirname(p)), only = ext(p) === 'pgn' ? ['pgn', 'html'] : ext(p) === 'ctg' ? ['ctg', 'cto', 'ctb'] : null
  return all.filter(n => stem(n).toLowerCase() === s && (only ? only.includes(ext(n)) : !['exe', 'pgn', 'cbv', 'ctg'].includes(ext(n)))).map(n => path.join(path.dirname(p), n))
}
async function install(w, p, password) {
  const progress = (d, s) => send(w, 'progress', { op: 'install', p: d, s })
  if ((await fsp.stat(p)).isDirectory()) {
    const f = []; await walk(p, x => f.push(x))
    const pick = l => f.filter(x => l.includes(ext(x)))
    const all = pick(['cbh', 'pgn', 'ctg']).length ? pick(['cbh', 'pgn', 'ctg']) : pick(['cbv', 'cbz']).length ? pick(['cbv', 'cbz']) : pick(['exe'])
    if (!all.length) fail('No databases or trainers were found in this folder.')
    const out = []; let foreign
    for (const x of all) { const r = await install(w, x, password); r.foreign ? foreign = r : out.push(...r.installed) }
    return out.length ? { installed: out } : foreign
  }
  const stage = library('Installing-' + crypto.randomUUID()); await fsp.mkdir(stage, { recursive: true })
  try {
    if (['exe', 'cbv', 'cbz'].includes(ext(p))) {
      try { await heavy.call({ op: 'install', path: p, to: stage, password }, 'install' + w.id, progress) } catch (e) { if (e.message === 'foreign') return { foreign: p }; throw e }
      const inner = []; await walk(stage, x => { if (['cbv', 'cbz'].includes(ext(x))) inner.push(x) })
      for (const x of inner) { await heavy.call({ op: 'install', path: x, to: path.dirname(x), password }, 'install' + w.id, progress); await fsp.rm(x) }
    } else if (DB.includes(ext(p))) {
      const l = await family(p); let n = 0
      for (const x of l) { progress(n++ / l.length, path.basename(x)); await fsp.cp(x, path.join(stage, path.basename(x)), { recursive: true }) }
    } else fail('This kind of file cannot be installed. Choose a setup program, an archive (.cbv) or a database.')
    const found = []; await walk(stage, x => { if (DB.includes(ext(x))) found.push(x) })
    if (!found.length) fail('Nothing that can be opened was found inside.')
    const to = free(library(stem(found[0]))); await fsp.rename(stage, to)
    tell('library'); return { installed: found.map(x => path.join(to, path.relative(stage, x))) }
  } finally { await fsp.rm(stage, { recursive: true, force: true }) }
}

// MARK: Downloads, checked before use

const jobs = new Map()
async function download({ url, size, sha }, to, onBytes = () => {}, signal) {
  await fsp.mkdir(path.dirname(to), { recursive: true })
  const part = to + '.part', hash = crypto.createHash('sha256'); let n = 0
  const r = await net.fetch(url, { signal }); if (!r.ok) fail('The download did not start. Try again later.')
  const f = await fsp.open(part, 'w')
  try { for await (const c of r.body) { hash.update(c); await f.write(c); n += c.length; onBytes(c.length) } } finally { await f.close() }
  if (n !== size || hash.digest('hex') !== sha) { await fsp.rm(part, { force: true }); fail('The download was damaged and has been removed. Try again.') }
  await fsp.rename(part, to)
}
async function busy(w, key, f) {   // one download of a kind at a time, with progress and a way to stop it
  if (jobs.has(key)) return; const a = new AbortController(); jobs.set(key, a)
  try { return await f(a.signal, (p, s) => tell('download', { key, p, s })) } catch (e) { if (a.signal.aborted) return; throw e } finally { jobs.delete(key); tell('download', { key, done: true }) }
}
const run = (cmd, args) => new Promise((yes, no) => spawn(cmd, args, { windowsHide: true, stdio: 'ignore' }).on('error', no).on('exit', c => c ? no(new Error('The file could not be unpacked.')) : yes()))
// MARK: Updates, from the releases on GitHub

let checking = false, installer = null
const older = (a, b) => { const x = a.split('.').map(Number), y = b.split('.').map(Number); for (let i = 0; i < 3; i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) < (y[i] || 0); return false }
async function checkUpdates(w, quiet) {
  if (process.windowsStore) { if (!quiet) shell.openExternal('ms-windows-store://downloadsandupdates'); return }   // the Store updates it
  if (checking) return; checking = true
  const page = 'https://github.com/tapariapurv/chessaic-reader/releases/latest', ask = o => dialog.showMessageBox(w, { type: 'info', title: 'ChessAic Reader', noLink: true, ...o }).then(r => r.response)
  try {
    const r = await net.fetch('https://api.github.com/repos/tapariapurv/chessaic-reader/releases/latest'); if (!r.ok) fail('The update server did not answer. Try again later.')
    const j = await r.json(), v = j.tag_name.replace(/^v/, ''), a = j.assets.find(a => a.name === 'ChessAic-Reader-Setup.exe'); set('updateCheck', Date.now())
    if (!older(app.getVersion(), v)) { if (!quiet) await ask({ message: 'You have the newest version', detail: 'ChessAic Reader ' + app.getVersion() }); return }
    const n = await ask({ message: `ChessAic Reader ${v} is available`, detail: `You have ${app.getVersion()}. The app closes, updates and opens again. Your games stay as they are.`, buttons: ['Install and Reopen', 'Later', 'What’s New'], cancelId: 1 })
    if (n === 2) shell.openExternal(page); if (n) return
    quiet = false   // from here on the user waits for it
    if (!a?.digest?.startsWith('sha256:')) fail('This release has no download for Windows.')
    const to = path.join(app.getPath('temp'), `ChessAic-Reader-${v.replace(/[^\d.]/g, '')}-Setup.exe`); let got = 0
    await download({ url: a.browser_download_url, size: a.size, sha: a.digest.slice(7) }, to, c => { got += c; if (!w.isDestroyed()) w.setProgressBar(got / a.size) })
    if (!w.isDestroyed()) w.setProgressBar(-1)
    installer = to; BrowserWindow.getAllWindows().forEach(x => x.close())   // boards with changes ask first; the installer starts once all are closed
  } catch (e) {
    if (!w.isDestroyed()) w.setProgressBar(-1)
    if (!quiet && await ask({ type: 'warning', message: 'The update did not work', detail: e.message, buttons: ['Open Download Page', 'Cancel'], cancelId: 1 }) === 0) shell.openExternal(page)
  } finally { checking = false }
}
app.on('will-quit', () => { if (installer) spawn(installer, ['--updated', '/S', '--force-run'], { detached: true, stdio: 'ignore' }).unref() })
function lend() { const e = engineList().find(e => e.program && !e.remote); if (!e) fail('Install an engine on this computer first.'); return remote.share(e.program, settings.lend.token) }
function engineList() {
  const l = engines.catalogue.map(e => { const at = path.join(data('Engines', e.id), 'program.txt'); return { id: e.id, name: e.name, text: e.text, size: e.get[0].size, program: exists(at) ? fs.readFileSync(at, 'utf8') : null } })
  const own = path.join(bundled, 'stockfish', process.platform === 'win32' ? 'stockfish.exe' : 'stockfish')
  if (!l[0].program && exists(own)) { l[0].program = own; l[0].builtIn = true }
  return [...l, ...(settings.engines || []).map(e => ({ ...e, own: true, program: e.program || 'remote' }))]
}
const installEngine = (w, id) => busy(w, 'engine.' + id, async (signal, progress) => {
  const e = engines.catalogue.find(x => x.id === id), dir = data('Engines', id)
  for (const g of e.get) {
    await fsp.rm(dir, { recursive: true, force: true }); let n = 0; const f = path.join(dir, g.file)
    await download(g, f, b => progress((n += b) / g.size), signal)
    let program = f
    if (ext(f) === 'zip') { await run(path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'tar.exe'), ['-xf', f, '-C', dir]); await fsp.rm(f); program = null; await walk(dir, x => { if (ext(x) === 'exe') program ??= x }) }
    if (program && await engines.test(program)) { fs.writeFileSync(path.join(dir, 'program.txt'), program); return tell('engines') }
  }
  await fsp.rm(dir, { recursive: true, force: true }); fail(e.name + ' does not run on this computer. Its processor is too old for it.')
})

// Endgame tables
const tableFolder = () => settings.tables || data('Endgame Tables')
const tableFiles = () => fs.readFileSync(path.join(res, 'syzygy.tsv'), 'utf8').trim().split('\n').map(l => { const [name, size, sha] = l.split('\t'); return { name, size: +size, sha, part: name.split('.')[0].replace('v', '').length < 5 ? 4 : 5 } })
const tables = () => { const l = tableFiles(); return { folder: tableFolder(), parts: [4, 5].map(n => { const f = l.filter(x => x.part === n), have = f.filter(x => exists(path.join(tableFolder(), x.name))); return { n, name: n === 4 ? 'Up to 4 pieces' : '5 pieces', size: f.reduce((a, x) => a + x.size, 0), done: have.length === f.length } }) } }
const openTables = () => live.call({ op: 'tables', path: tableFolder() }).catch(() => 0)
const getTables = (w, n) => busy(w, 'tables', async (signal, progress) => {
  const l = tableFiles().filter(x => x.part <= n && !exists(path.join(tableFolder(), x.name))), all = l.reduce((a, x) => a + x.size, 0); let got = 0
  await Promise.all([1, 2, 3, 4].map(async () => { let x; while ((x = l.shift())) await download({ ...x, url: `https://tablebase.lichess.ovh/tables/standard/3-4-5-${x.name.endsWith('w') ? 'wdl' : 'dtz'}/${x.name}` }, path.join(tableFolder(), x.name), b => progress((got += b) / all), signal) }))
  await openTables()
})

// MARK: Videos and sounds. Windows Media files are converted once, then kept

const converting = new Map()
async function media(w, p) {
  if (!exists(p)) { const d = path.dirname(p), n = path.basename(p).toLowerCase(), f = exists(d) && fs.readdirSync(d).find(x => x.toLowerCase() === n); if (!f) return null; p = path.join(d, f) }
  if (!['wmv', 'wma', 'avi', 'asf', 'mpg', 'mpeg'].includes(ext(p))) return 'media://file/' + encodeURIComponent(p)
  const to = data('Converted Videos', `${stem(p)}-${fs.statSync(p).size}.webm`), done = 'media://file/' + encodeURIComponent(to)
  if (exists(to)) return done
  if (!converting.has(to)) converting.set(to, (async () => {
    const seconds = duration(p), part = to + '.part'; fs.mkdirSync(path.dirname(to), { recursive: true })
    const tool = process.platform === 'win32' ? path.join(bundled, 'ffmpeg', 'ffmpeg.exe') : process.env.CHESSAIC_FFMPEG || 'ffmpeg'
    const a = ['-nostdin', '-v', 'error', '-stats_period', '0.3', '-progress', 'pipe:1', '-i', p, '-c:v', 'libvpx', '-deadline', 'realtime', '-cpu-used', '5', '-b:v', '1800k', '-g', '60', '-c:a', 'libopus', '-b:a', '96k', '-f', 'webm', '-y', part]
    await new Promise((yes, no) => {
      const c = spawn(tool, a, { windowsHide: true, stdio: ['ignore', 'pipe', 'ignore'] })
      c.stdout.on('data', d => { const m = /out_time_us=(\d+)/.exec(d); if (m) tell('converting', { path: p, p: seconds ? Math.min(1, m[1] / 1e6 / seconds) : 0 }) })
      c.on('error', () => no(new Error('The video could not be converted.'))).on('exit', k => k ? no(new Error('The video could not be converted.')) : yes()); app.once('will-quit', () => c.kill())
    })
    fs.renameSync(part, to)
  })().finally(() => converting.delete(to)))
  await converting.get(to); return done
}
function duration(p) {   // from the File Properties object of a Windows Media file
  const b = Buffer.alloc(65536), f = fs.openSync(p, 'r'); try { fs.readSync(f, b, 0, b.length, 0) } finally { fs.closeSync(f) }
  const i = b.indexOf(Buffer.from('a1dcab8c47a9cf118ee400c00c205365', 'hex')); return i < 0 || i + 88 > b.length ? 0 : Number(b.readBigUInt64LE(i + 64)) / 1e7 - Number(b.readBigUInt64LE(i + 80)) / 1e3
}
protocol.registerSchemesAsPrivileged([{ scheme: 'media', privileges: { stream: true, supportFetchAPI: true } }])
const TYPES = { webm: 'video/webm', mp4: 'video/mp4', m4a: 'audio/mp4', mp3: 'audio/mpeg', wav: 'audio/wav', ogg: 'audio/ogg', png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif', bmp: 'image/bmp' }
function serve(req) {   // with ranges, so that jumping in a video works
  const p = decodeURIComponent(new URL(req.url).pathname.slice(1)), type = TYPES[ext(p)]
  if (!type || !exists(p)) return new Response(null, { status: 404 })
  const size = fs.statSync(p).size, m = /bytes=(\d+)-(\d*)/.exec(req.headers.get('range') || ''), a = m ? +m[1] : 0, b = m && m[2] ? Math.min(+m[2], size - 1) : size - 1
  if (a > b) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${size}` } })
  return new Response(Readable.toWeb(fs.createReadStream(p, { start: a, end: b })), { status: m ? 206 : 200, headers: { 'Content-Type': type, 'Content-Length': String(b - a + 1), 'Accept-Ranges': 'bytes', ...(m && { 'Content-Range': `bytes ${a}-${b}/${size}` }) } })
}

// MARK: What the screens can ask for

// MARK: My Games on several computers

const cloud = require('./cloud'); let cloudBusy = null, cloudTimer = null, cloudSaid = { at: 0, error: '' }
function device() { if (!settings.device) set('device', (require('os').hostname().replace(/\.local$|[^\w -]/g, '').slice(0, 24) || 'PC') + '-' + require('crypto').randomBytes(3).toString('hex')); return settings.device }
function cloudPlace(c = settings.cloud) {
  if (c.kind === 'folder') return cloud.folder(c.path)
  let password = ''; try { password = safeStorage.decryptString(Buffer.from(c.secret, 'base64')) } catch { fail('Enter the password of your server again.') }
  return cloud.server({ url: c.url, user: c.user, password })
}
function shareGames() {
  if (!settings.cloud) return Promise.resolve()
  return cloudBusy ||= (async () => {
    const file = k => k === 'My Games' ? myGames() : library(k + '.pgn')
    try {
      await cloud.round(cloudPlace(), data('Shared Games'), device(), async (kind, name) => {
        const r = await live.call({ op: 'shareGames', kind, name, file: file(kind), dir: data('Shared Games') })
        if (r && r.added + r.removed) { for (const c of [live, heavy]) await c.call({ op: 'close', db: file(kind) }); tell('changed', file(kind)); tell('library') }
        return r
      }); cloudSaid = { at: Date.now(), error: '' }
    } catch (e) { cloudSaid.error = e.message }
    cloudBusy = null; tell('cloud', cloudSaid)
  })()
}
function cloudSoon(ms = 4000) { clearTimeout(cloudTimer); if (settings.cloud) cloudTimer = setTimeout(() => shareGames().then(() => cloudSoon(settings.cloud?.kind === 'server' ? 300000 : 60000)), ms) }
const cloudState = () => ({ places: cloud.places(), now: settings.cloud ? { kind: settings.cloud.kind, name: settings.cloud.name } : null, device: device(), ...cloudSaid })

const HOSTS = ['explorer.lichess.org', 'lichess.org', 'api.chess.com', 'www.chessdb.cn', 'tablebase.lichess.ovh']
// MARK: The Online Database

const online = require('./online'), onlineFile = () => library('Online Database.chessaic')
const FULL = 8e8   // ponytail: the core is 32-bit and reads the file whole; split the file by years if readers need more
const onlineState = async () => ({ file: onlineFile(), size: exists(onlineFile()) ? fs.statSync(onlineFile()).size : 0, auto: settings.onlineAuto !== false, at: settings.onlineAt || 0,
  ...(exists(onlineFile()) ? await heavy.call({ op: 'online', path: onlineFile() }) : { count: 0, issues: [], newest: 0 }) })
/// Runs `f(add, dir, signal, progress)`; what was added stays, also when it is stopped half way.
const feed = (w, f) => busy(w, 'online', async (signal, progress) => {
  const dir = await fsp.mkdtemp(path.join(app.getPath('temp'), 'chessaic-')), to = onlineFile(); let n = 0; fs.mkdirSync(library(), { recursive: true })
  for (const c of [live, heavy]) await c.call({ op: 'close', db: to })
  try {
    await f(async (file, issue) => {
      signal.throwIfAborted(); if (exists(to) && fs.statSync(to).size > FULL) fail('The Online Database is full. What has been added stays.')
      n += await heavy.call({ op: 'onlineAdd', file, to, issue })
    }, dir, signal, progress)
  } finally { await heavy.call({ op: 'onlineEnd' }).catch(() => {}); await fsp.rm(dir, { recursive: true, force: true }); if (n) { tell('changed', to); tell('library') } }
  return n
})
/// The issues of the last `weeks`, or, without a number, only those that came out since the last time.
const onlineGet = (w, weeks) => feed(w, async (add, dir, signal, progress) => {
  const get = (u, o) => net.fetch(u, o), last = await online.newest(get, signal), have = new Set((await onlineState()).issues), from = weeks ? last - weeks + 1 : Math.max(...have, last - 26) + 1
  await online.issues(Array.from({ length: Math.max(0, last - Math.max(from, 920) + 1) }, (_, i) => last - i).filter(n => !have.has(n)), dir, get, add, signal, progress); set('onlineAt', Date.now())
})
const onlineAdd = (w, file) => feed(w, async (add, dir, signal, progress) => { const all = fs.statSync(file).size; let got = 0; await online.read(file, dir, p => add(p, 0), signal, k => progress((got += k) / all)) })
function onlineSoon() { if (settings.onlineAuto !== false && exists(onlineFile()) && Date.now() - (settings.onlineAt || 0) > 864e5) onlineGet().catch(() => {}) }

/// The Player Encyclopedia: FIDE's own monthly list, kept here; the rating history and a free photo are fetched for the player who is looked at.
const fideFile = () => data('Players', 'FIDE.tab'), fide = () => ({ file: fideFile(), at: exists(fideFile()) ? fs.statSync(fideFile()).mtimeMs : 0 })
const fideGet = w => busy(w, 'fide', async (signal, progress) => {
  const dir = await fsp.mkdtemp(path.join(app.getPath('temp'), 'chessaic-')), zip = path.join(dir, 'l.zip')
  try {
    const r = await net.fetch('https://ratings.fide.com/download/players_list.zip', { signal }); if (!r.ok) fail('FIDE does not answer. Try again later.')
    const all = +r.headers.get('content-length') || 46e6, f = await fsp.open(zip, 'w'); let n = 0
    try { for await (const c of r.body) { await f.write(c); progress(Math.min(1, (n += c.length) / all) * 0.7) } } finally { await f.close() }
    await run(online.tar, ['-xf', zip, '-C', dir]); signal.throwIfAborted(); const t = fs.readdirSync(dir).find(x => x.endsWith('.txt')); if (!t) fail('FIDE has changed its list. Look for a new version of this app.')
    fs.mkdirSync(data('Players'), { recursive: true }); await heavy.call({ op: 'fideMake', from: path.join(dir, t), path: fideFile() }); return true
  } finally { await fsp.rm(dir, { recursive: true, force: true }) }
})
const person = async (w, id, photos) => {
  id = Number(id); if (!Number.isSafeInteger(id) || id <= 0) fail('Unknown player')
  const keep = data('Players', id + '.json'), old = exists(keep) ? JSON.parse(fs.readFileSync(keep, 'utf8')) : null; if (old && Date.now() - old.at < 30 * 864e5 && (old.photo !== undefined || !photos)) return old
  const p = { at: Date.now(), history: old?.history || [] }, get = async (u, o) => { const r = await net.fetch(u, { ...o, signal: AbortSignal.timeout(15000) }); if (!r.ok) fail('No answer'); return r }
  const MONTHS = 'JanFebMarAprMayJunJulAugSepOctNovDec', history = async () => {
    const l = JSON.parse((await (await get(`https://ratings.fide.com/a_chart_data.phtml?event=${id}&period=0`, { method: 'POST', headers: { 'X-Requested-With': 'XMLHttpRequest' } })).text()).replace(/^\uFEFF/, ''))
    p.history = l.map(x => { const [y, m] = String(x.date_2).split('-'); return { y: +y, m: MONTHS.indexOf(m) / 3, v: [+x.rating || 0, +x.rapid_rtng || 0, +x.blitz_rtng || 0] } }).filter(x => x.y && x.m >= 0)
  }, photo = async () => {
    const api = async (site, q) => (await get(`https://${site}/w/api.php?format=json&action=query&${new URLSearchParams(q)}`)).json(), first = r => Object.values(r.query?.pages || {})[0]
    const name = first(await api('www.wikidata.org', { generator: 'search', gsrsearch: `haswbstatement:P1440=${id}`, gsrlimit: 1, prop: 'pageprops' }))?.pageprops?.page_image_free; p.photo = null; if (!name) return
    const i = first(await api('commons.wikimedia.org', { titles: 'File:' + name, prop: 'imageinfo', iiprop: 'url|extmetadata', iiurlwidth: 320, iiextmetadatafilter: 'Artist|LicenseShortName' }))?.imageinfo?.[0]; if (!i?.thumburl || !/\.wikimedia\.org$/.test(new URL(i.thumburl).host)) return
    const r = await get(i.thumburl), kind = r.headers.get('content-type') || ''; if (!/^image\/(jpeg|png|webp)/.test(kind)) return
    const plain = s => String(s || '').replace(/<[^>]*>/g, '').replace(/&amp;/g, '&').trim().slice(0, 80)
    p.photo = { src: `data:${kind.split(';')[0]};base64,` + Buffer.from(await r.arrayBuffer()).toString('base64'), by: plain(i.extmetadata?.Artist?.value), license: plain(i.extmetadata?.LicenseShortName?.value), page: i.descriptionurl }
  }
  const got = await Promise.allSettled([history(), photos ? photo() : 0]); if (got[0].status === 'fulfilled') { fs.mkdirSync(data('Players'), { recursive: true }); writeSafely(keep, JSON.stringify(p)) }
  return p
}

const filters = { text: [{ name: 'Texts and web pages', extensions: ['html', 'htm', 'txt', 'md'] }], any: [{ name: 'Chess files', extensions: ['cbh', 'pgn', 'chessaic', 'ctg', 'cbv', 'cbz', 'exe'] }], pgn: [{ name: 'PGN', extensions: ['pgn'] }], games: [{ name: 'Games', extensions: ['pgn', 'zip', '7z'] }], exe: [{ name: 'Chess engines', extensions: ['exe'] }], ctg: [{ name: 'Opening books', extensions: ['ctg'] }] }
// MARK: The language model, of the reader's choice

const AI = { anthropic: ['Anthropic (Claude)', 'https://api.anthropic.com/v1'], openai: ['OpenAI', 'https://api.openai.com/v1'], gemini: ['Google Gemini', 'https://generativelanguage.googleapis.com/v1beta/openai'], mistral: ['Mistral', 'https://api.mistral.ai/v1'], xai: ['xAI (Grok)', 'https://api.x.ai/v1'], deepseek: ['DeepSeek', 'https://api.deepseek.com/v1'], groq: ['Groq', 'https://api.groq.com/openai/v1'], openrouter: ['OpenRouter', 'https://openrouter.ai/api/v1'], ollama: ['Ollama', 'http://localhost:11434/v1', true], lmstudio: ['LM Studio', 'http://localhost:1234/v1', true], custom: ['Your own address', '', true] }   // true: on a computer of the reader's, so the address can be changed
const aiJobs = new Map()
/** Keys are kept encrypted in their own file. The pages learn only whether there is one. */
const aiKeys = () => { try { return JSON.parse(fs.readFileSync(data('ai-keys.json'), 'utf8')) } catch { return {} } }
const isPrivate = u => { const s = u.hostname.replace(/^\[|\]$/g, '').toLowerCase(), p = s.split('.').map(Number); return s === 'localhost' || s === '::1' || s.endsWith('.local') || (p.length === 4 && p.every(n => n >= 0 && n < 256) ? p[0] === 10 || p[0] === 127 || p[0] === 192 && p[1] === 168 || p[0] === 172 && p[1] > 15 && p[1] < 32 || p[0] === 100 && p[1] > 63 && p[1] < 128 : !/[.:]/.test(s)) }
function aiState() {
  const keys = aiKeys(), id = AI[settings.ai] ? settings.ai : 'anthropic', [name, url, own] = AI[id], at = own ? settings['ai.url.' + id] ?? url : url, model = settings['ai.model.' + id] || ''; let home = false; try { home = isPrivate(new URL(at)) } catch {}
  return { id, name, own: !!own, url: at, model, home, key: !!keys[id], reviews: settings['ai.reviews.' + id] ?? true, ready: !!(model && at && (own || keys[id])), services: Object.entries(AI).map(([k, v]) => [k, v[0]]) }
}
async function aiFetch(where, body, signal) {
  const s = aiState(), c = aiKeys()[s.id]; let u, key = ''; try { u = new URL(s.url.trim().replace(/\/+$/, '') + where) } catch {}
  if (!u || !/^https?:$/.test(u.protocol)) fail('The address should look like http://localhost:11434/v1.')
  if (u.protocol !== 'https:' && !isPrivate(u)) fail('Use an https address for a model outside your own network.')
  if (c) try { key = safeStorage.decryptString(Buffer.from(c, 'base64')) } catch { fail('Enter the key again.') }
  let r; try { r = await fetch(u, { method: body ? 'POST' : 'GET', redirect: 'error', signal, headers: { ...body && { 'Content-Type': 'application/json' }, ...s.id === 'anthropic' ? { 'x-api-key': key, 'anthropic-version': '2023-06-01' } : key && { Authorization: 'Bearer ' + key } }, body: body && JSON.stringify(body) }) }   // a key goes to the address it was given for, never on to another
  catch (e) { if (signal?.aborted) fail('cancelled'); fail(s.own ? `Nothing answers at ${s.url}. Is ${s.id === 'custom' ? 'the server' : s.name} running?` : `${s.name} cannot be reached. Check the internet connection.`) }
  if (!r.ok) { let t; try { const e = JSON.parse(await r.text()); t = (Array.isArray(e) ? e[0] : e).error } catch {} t = t?.message ?? t; fail(r.status === 401 || r.status === 403 ? `${s.name} did not accept the key.` : typeof t === 'string' ? t.slice(0, 300) : `${s.name} answered with error ${r.status}.`) }
  return r
}
/** What the service has; models that do not write are left out. */
async function aiModels() {
  const s = aiState(), l = ((await (await aiFetch('/models', null, AbortSignal.timeout(20000))).json()).data || []).map(m => String(m.id)).filter(m => !/embed|whisper|tts|dall-e|image|moderation|audio|realtime|transcribe|sora|veo|imagen/i.test(m)).sort()
  if (!l.length) fail('No models there yet.'); if (!s.model && s.own && aiState().id === s.id) set('ai.model.' + s.id, l[0]); return l
}
/** talk: [{mine, text}]. The answer so far goes to the window as it comes. */
async function aiAsk(w, id, system, talk) {
  const s = aiState(), claude = s.id === 'anthropic', stop = new AbortController(), said = talk.map(t => ({ role: t.mine ? 'user' : 'assistant', content: t.text })), clean = t => t.replace(/<think>[\s\S]*?(<\/think>|$)/g, '').trim(); let all = '', rest = ''
  aiJobs.set(id, stop); const timer = setTimeout(() => stop.abort(), 300000)
  try {
    const r = await aiFetch(claude ? '/messages' : '/chat/completions', { model: s.model, stream: true, ...claude ? { system, max_tokens: 8000, messages: said } : { messages: [{ role: 'system', content: system }, ...said] } }, stop.signal), d = new TextDecoder()
    for await (const b of r.body) {
      if (w.isDestroyed()) stop.abort(); const l = (rest + d.decode(b, { stream: true })).split('\n'); rest = l.pop(); const was = all
      for (const t of l) { if (!t.startsWith('data:')) continue; let j; try { j = JSON.parse(t.slice(5)) } catch { continue } if (j.error) fail(String(j.error.message ?? j.error).slice(0, 300)); all += (claude ? j.delta?.text : j.choices?.[0]?.delta?.content) || '' }
      if (all !== was) send(w, 'ai', { id, text: clean(all) })
    }
  } catch (e) { if (stop.signal.aborted) fail('cancelled'); throw e } finally { clearTimeout(timer); aiJobs.delete(id) }
  return clean(all) || fail(`${s.model} gave no answer.`)
}
function aiKey(w, key) {
  const { id } = aiState(), k = aiKeys(); key = key.trim(); if (key && !safeStorage.isEncryptionAvailable()) fail('This computer cannot keep a key safely.')
  if (key) k[id] = safeStorage.encryptString(key).toString('base64'); else delete k[id]; writeSafely(data('ai-keys.json'), JSON.stringify(k))
}

const calls = {
  ai: aiState, aiModels, aiAsk, aiKey, aiStop: (w, id) => aiJobs.get(id)?.abort(),
  core, settings: () => settings, set: (w, k, v) => set(k, v), openWindow: (w, k, a) => { openWindow(k, a) }, cancel: (w, op) => { live.cancel(op + w.id); heavy.cancel(op + w.id) },
  fide, fideGet, person,
  online: onlineState, onlineGet, onlineAdd, onlineAuto: (w, on) => set('onlineAuto', on),
  cloud: cloudState, cloudNow: async () => { await shareGames(); return cloudState() },
  cloudUse: async c => {
    if (c?.kind === 'server') { const { password, ...r } = c; await cloud.server(c).list(); if (!safeStorage.isEncryptionAvailable()) fail('This computer cannot keep a password safely.'); c = { ...r, name: new URL(/^https?:/i.test(c.url) ? c.url : 'https://' + c.url).hostname, secret: safeStorage.encryptString(password).toString('base64') } }
    else if (c) await cloud.folder(c.path).list()
    await cloudBusy; cloudSaid = { at: 0, error: '' }; set('cloud', c || null); if (c) { await shareGames(); cloudSoon(60000) } else clearTimeout(cloudTimer); return cloudState()
  },
  checkUpdates: w => checkUpdates(w), autoUpdate: w => { if (Date.now() - (settings.updateCheck || 0) > 864e5) return checkUpdates(w, true) },
  databases, myGames: async () => { if (!exists(myGames())) { fs.mkdirSync(library(), { recursive: true }); fs.writeFileSync(myGames(), '') } return myGames() },
  repertoire: (w, black) => { const p = repertoire(black); if (!exists(p)) { fs.mkdirSync(library(), { recursive: true }); fs.writeFileSync(p, '') } return p },
  memory: (w, m) => { const p = library('Repertoire Training.json'); if (m) return writeSafely(p, JSON.stringify(m)); try { return JSON.parse(fs.readFileSync(p, 'utf8')) } catch { return {} } },
  readyMade: () => fs.readFileSync(path.join(res, 'repertoires.pgn'), 'utf8'),
  pin: (w, on) => w.kids?.forEach(k => k.setAlwaysOnTop(!!on)),
  // A recording is written as it comes, so that a long one never fills the memory
  filmStart: async (w, db, name, kind) => {
    const d = side(db), s = String(name || '').replace(/[\\/:*?"<>|]/g, ' ').trim().slice(0, 80) || 'Video'; if (!['mp4', 'webm'].includes(kind)) throw new Error('This kind of video is not supported.'); await fsp.mkdir(d, { recursive: true })
    let to = path.join(d, `${s}.${kind}`), n = 2; while (exists(to) || exists(to.replace(/\w+$/, 'txt'))) to = path.join(d, `${s} ${n++}.${kind}`); w.film = to; await fsp.writeFile(to + '.part', ''); return to
  },
  filmAdd: (w, to, b) => { if (to !== w.film) throw new Error('This recording has ended.'); return fsp.appendFile(to + '.part', b) },
  filmEnd: async (w, to, db) => {   // the index goes to the front, so that jumping is quick everywhere
    if (to !== w.film) throw new Error('This recording has ended.'); w.film = null; const part = to + '.part', neat = `${to}.neat.${ext(to)}`, tool = process.platform === 'win32' ? path.join(bundled, 'ffmpeg', 'ffmpeg.exe') : process.env.CHESSAIC_FFMPEG || 'ffmpeg'
    const good = await new Promise(f => spawn(tool, ['-nostdin', '-v', 'error', '-i', part, '-c', 'copy', ...ext(to) === 'mp4' ? ['-movflags', '+faststart'] : [], '-y', neat], { windowsHide: true, stdio: 'ignore' }).on('error', () => f(false)).on('exit', k => f(!k)))
    if (good) { await fsp.rename(neat, to); await fsp.rm(part) } else { await fsp.rm(neat, { force: true }); await fsp.rename(part, to) }
    tell('changed', db); return to
  },
  addFilms: async (w, db) => {
    const l = (await dialog.showOpenDialog(w, { properties: ['openFile', 'multiSelections'], filters: [{ name: 'Videos', extensions: ['mp4', 'webm', 'mov', 'wmv', 'avi'] }] })).filePaths, d = side(db)
    if (l.length) await fsp.mkdir(d, { recursive: true }); for (const f of l) await fsp.cp(f, path.join(d, path.basename(f)), { force: false }); return l.length
  },
  films: (w, db) => [path.dirname(db), side(db)].flatMap(d => exists(d) && fs.statSync(d).isDirectory() ? fs.readdirSync(d).filter(f => /\.(wmv|mp4|avi|webm|mov)$/i.test(f)).map(f => path.join(d, f)) : []),
  makeDisc: async (w, db, name) => {   // a folder with everything that belongs on the disc
    const at = (await dialog.showOpenDialog(w, { title: 'Where should the DVD folder go?', buttonLabel: 'Save Here', properties: ['openDirectory', 'createDirectory'] })).filePaths[0]; if (!at) return null
    const s = name.replace(/[\\/:*?"<>|]/g, ' ').trim().slice(0, 60) || 'Database', to = free(path.join(at, s + ' DVD')); await fsp.mkdir(to)
    try {
      for (const d of ['For ChessBase', 'Texts']) await fsp.mkdir(path.join(to, d)); await core(w, { op: 'disc', db, name, to })
      const pgn = (await fsp.readdir(to)).find(f => ext(f) === 'pgn'); if (exists(side(db))) await fsp.cp(side(db), path.join(to, stem(pgn) + '.html'), { recursive: true })
    } catch (e) { await fsp.rm(to, { recursive: true, force: true }); throw e }
    shell.openPath(to); return to
  },
  newDatabase: (w, name) => { const p = free(library(name.replace(/[\\/:*?"<>|]/g, ' ').trim() + '.pgn')); fs.mkdirSync(library(), { recursive: true }); fs.writeFileSync(p, ''); tell('library'); return p },
  open: async (w, p) => { if (!DB.includes(ext(p))) return install(w, p); if (!p.startsWith(library()) && !(settings.linked || []).includes(p)) { set('linked', [...settings.linked || [], p]); tell('library') } return { open: p } },
  install, runForeign: (w, p) => shell.openPath(p), reveal: (w, p) => shell.showItemInFolder(p), link: (w, u) => { if (/^https?:/.test(u)) shell.openExternal(u) },
  removeDatabase: async (w, p) => {   // to the Recycle Bin, or only off the list when it lies elsewhere
    for (const c of [live, heavy]) await c.call({ op: 'close', db: p })
    if ((settings.linked || []).includes(p)) set('linked', settings.linked.filter(x => x !== p))
    else { const d = path.dirname(p), others = []; if (d !== library()) await walk(d, x => { if (DB.includes(ext(x)) && x !== p) others.push(x) }); for (const x of d === library() || others.length ? await family(p) : [d]) await shell.trashItem(x) }
    tell('library')
  },
  chooseFile: async (w, kind) => (await dialog.showOpenDialog(w, { properties: ['openFile'], filters: [...filters[kind] || filters.any, { name: 'All files', extensions: ['*'] }] })).filePaths[0],
  chooseFolder: async w => (await dialog.showOpenDialog(w, { properties: ['openDirectory'] })).filePaths[0],
  chooseSave: async (w, name) => (await dialog.showSaveDialog(w, { defaultPath: name, filters: filters.pgn })).filePath,
  coach: (w, change) => {   // reviewed games and puzzles, changed in one place so that two windows cannot overwrite each other
    const p = library('Coach.json'); let m = {}; try { m = JSON.parse(fs.readFileSync(p, 'utf8')) } catch (e) { if (exists(p)) { if (change) fs.copyFileSync(p, p + '.damaged') } }
    if (change) { m.games = { ...m.games, ...change.games }; const was = m.puzzles || {}, l = { ...was }; for (const k in change.puzzles) l[k] = change.answer || !was[k] ? change.puzzles[k] : was[k]; m.puzzles = l; writeSafely(p, JSON.stringify(m)) } return m
  },
  readPGN: (w, p) => { if (ext(p) !== 'pgn' || !path.resolve(p).startsWith(library() + path.sep)) fail('This is not one of your databases.'); return fs.readFileSync(p, 'utf8') },
  saveBytes: async (w, name, b) => { const e = path.extname(name).slice(1), p = (await dialog.showSaveDialog(w, { defaultPath: name, filters: [{ name: e.toUpperCase(), extensions: [e] }] })).filePath; if (p) fs.writeFileSync(p, b); return !!p },
  exportText: async (w, name, text) => { const p = (await dialog.showSaveDialog(w, { defaultPath: name })).filePath; if (p) fs.writeFileSync(p, text); return !!p },
  engines: () => engineList(), installEngine, stop: (w, key) => jobs.get(key)?.abort(),
  removeEngine: async (w, id) => { if ((settings.engines || []).some(e => e.id === id)) set('engines', settings.engines.filter(e => e.id !== id)); else await fsp.rm(data('Engines', id), { recursive: true, force: true }); tell('engines') },
  addEngine: async (w, p) => { const n = await engines.test(p); if (!n) fail('This program is not a chess engine (UCI).'); set('engines', [...settings.engines || [], { id: 'own-' + Date.now(), name: n, text: 'Added by you.', program: p }]); tell('engines') },
  addRemote: async (w, r) => { if (r.kind === 'ssh') remote.sshArgs(r); else { const a = remote.address(r.url); r = { ...r, url: a.url, token: r.token || a.token } } const n = await engines.test(null, r); if (!n) fail('The other computer answered, but not with a chess engine.'); const id = 'remote-' + Date.now(); set('engines', [...settings.engines || [], { id, name: n, text: 'On ' + (r.kind === 'ssh' ? r.host : new URL(r.url).hostname), remote: r }]); tell('engines'); return id },
  lend: async (w, on) => { if (on != null) { if (on && !settings.lend?.token) set('lend', { token: require('node:crypto').randomBytes(12).toString('base64url') }); if (on) await lend(); else remote.stopSharing(); set('lend', { ...settings.lend, on }) } return { on: remote.sharing(), codes: remote.addresses().map(a => ({ ...a, code: `ws://${a.ip}:${remote.PORT}#${settings.lend?.token || ''}` })) } },
  engineOpen: (w, id) => { const e = engineList().find(x => x.id === id && x.program) || engineList().find(x => x.program); if (!e) return null; const n = (e.remote ? engines.openRemote : engines.open)(e.remote || e.program, (i, l) => send(w, 'engine', { i, l }), (i, why) => send(w, 'engineEnd', { i, why })); (w.engines ??= []).push(n); return { i: n, name: e.name, id: e.id } },
  engineSend: (w, i, s) => engines.send(i, s), engineClose: (w, i) => engines.close(i), cores: () => require('node:os').availableParallelism(),
  tables, getTables, tableFolder: async (w, p) => { set('tables', p); await openTables() },
  places: () => [...['Desktop', 'Documents', 'Downloads'].map(n => [n, app.getPath(n.toLowerCase())]), ...(process.platform === 'win32' ? 'DEFGHIJKLMNOPQRSTUVWXYZ'.split('').map(c => c + ':\\').filter(exists).map(p => ['Drive ' + p[0], p]) : [])],
  browse: (w, d) => fs.readdirSync(d, { withFileTypes: true }).filter(e => !e.name.startsWith('.') && !e.name.startsWith('$')).map(e => ({ name: e.name, path: path.join(d, e.name), dir: e.isDirectory(), kind: ext(e.name) })).filter(e => e.dir || DB.concat('cbv', 'cbz', 'exe').includes(e.kind)).sort((a, b) => b.dir - a.dir || a.name.localeCompare(b.name)),
  media, folderFiles: (w, d) => exists(d) ? fs.readdirSync(d) : [],
  fetch: async (w, u, q) => { const x = new URL(u); if (x.protocol !== 'https:' || !HOSTS.includes(x.host)) fail('Unknown address'); for (const k in q) x.searchParams.set(k, q[k]); const r = await net.fetch(x.href, { headers: { Accept: u.includes('/api/games/') ? 'application/x-chess-pgn' : 'application/json' } }); if (!r.ok) fail(r.status === 404 ? 'Nothing was found under this name.' : r.status === 401 || r.status === 403 ? 'The server needs a sign-in for this.' : 'The server is busy. Try again in a minute.'); return r.text() },
  dirty: (w, d) => { w.dirty = d }, closeNow: w => { w.sure = true; w.close() }, title: (w, t) => w.setTitle(t), print: w => new Promise(y => w.webContents.print({ printBackground: true }, () => y())), fullScreen: w => w.setFullScreen(!w.isFullScreen()),
  copy: (w, s) => clipboard.writeText(s), paste: () => clipboard.readText(), appearance: (w, v) => { set('appearance', v); nativeTheme.themeSource = v },
  mail: (w, subject, body) => shell.openExternal(`mailto:?subject=${encodeURIComponent(subject)}&body=${encodeURIComponent(body.slice(0, 1800))}`), about: () => app.getVersion(),
  notices: () => shell.openPath(path.join(app.isPackaged ? res : path.join(res, '..'), 'THIRD_PARTY_NOTICES.md')),
}
ipcMain.handle('call', async (e, name, a) => {   // errors come back as values, so that only their words are shown
  try { if (!Object.hasOwn(calls, name)) fail('Unknown request'); const f = calls[name], w = BrowserWindow.fromWebContents(e.sender); return { ok: await f(w, ...a) } } catch (x) { return { error: x.message } }
})

const openFiles = argv => argv.slice(1).filter(a => DB.concat('cbv', 'cbz').includes(ext(a)) && exists(a))
function openArgs(argv) { const l = openFiles(argv); openWindow('database', l.length ? { open: l } : {}); const w = windows.get('database'); if (l.length) send(w, 'open', l) }
app.on('second-instance', (e, argv) => openArgs(argv))
app.on('window-all-closed', () => app.quit())
app.on('will-quit', engines.closeAll)
app.whenReady().then(() => {
  if (process.windowsStore && !exists(library()) && exists(data('Library'))) fs.cpSync(data('Library'), library(), { recursive: true })   // games from the version outside the Store
  cloudSoon(3000); setTimeout(onlineSoon, 15000); if (settings.lend?.on) try { lend().catch(() => {}) } catch {}
  protocol.handle('media', serve); nativeTheme.themeSource = settings.appearance || 'system'; Menu.setApplicationMenu(null)
  fs.mkdirSync(library(), { recursive: true }); for (const n of fs.readdirSync(library())) if (n.startsWith('Installing-')) fs.rmSync(library(n), { recursive: true, force: true })
  openTables(); openArgs(app.isPackaged ? process.argv : process.argv.slice(1))
  if (process.env.CHESSAIC_TEST) require(process.env.CHESSAIC_TEST)({ calls, openWindow, app, BrowserWindow, live, heavy })
})

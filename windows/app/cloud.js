// My Games on several computers: through a folder that a cloud service copies, or a WebDAV server.
// The merging is in the core (SharedGames.swift). Each computer writes only its own files, so nothing is ever overwritten.
const fs = require('fs'), path = require('path'), os = require('os'), { near } = require('./remote')
const FOLDER = 'ChessAic Reader', KINDS = ['My Games', 'White Repertoire', 'Black Repertoire'], MAX = 200e6
const shared = n => /^[^/\\]+\.pgn$/.test(n) && KINDS.some(k => n.startsWith(k + ' ('))

/** Folders of cloud services on this computer. */
function places() {
  const home = os.homedir(), is = p => { try { return fs.statSync(p).isDirectory() } catch { return false } }, l = []
  for (const v of ['OneDriveConsumer', 'OneDriveCommercial', 'OneDrive']) if (process.env[v] && !l.some(x => x.path === process.env[v])) l.push({ name: v === 'OneDriveCommercial' ? 'OneDrive for work' : 'OneDrive', path: process.env[v] })
  if (process.platform === 'win32') for (const d of 'DEFGHIJKLMNOPQRSTUVWXYZ') l.push({ name: 'Google Drive', path: d + ':\\My Drive' })
  l.push({ name: 'Google Drive', path: path.join(home, 'My Drive') }, { name: 'Google Drive', path: path.join(home, 'Google Drive') }, { name: 'Dropbox', path: path.join(home, 'Dropbox') }, { name: 'iCloud Drive', path: path.join(home, 'iCloudDrive') })
  return l.filter(x => is(x.path))
}

function folder(root) {
  const dir = path.join(root, FOLDER)
  return {
    async list() {
      if (!fs.existsSync(root)) throw new Error('The cloud folder is not there. Is its app running?')
      await fs.promises.mkdir(dir, { recursive: true }); const l = []
      for (const n of await fs.promises.readdir(dir)) if (shared(n)) { const s = await fs.promises.stat(path.join(dir, n)); if (s.size < MAX) l.push({ name: n, tag: s.size + '.' + s.mtimeMs }) }
      return l
    },
    get: n => fs.promises.readFile(path.join(dir, n)), put: (n, d) => fs.promises.writeFile(path.join(dir, n), d)
  }
}

function server({ url, user, password }) {
  if (!/^https?:\/\//i.test(url)) url = 'https://' + url
  const u = new URL(url); if (u.protocol === 'http:' && !near(u.hostname)) throw new Error('This server needs an address that begins with https://, or your password could be read on the way.')
  const base = u.href.replace(/\/*$/, '/') + encodeURIComponent(FOLDER) + '/', auth = 'Basic ' + Buffer.from(`${user}:${password}`).toString('base64')
  const ask = async (method, n, body, headers, ok = []) => {
    let r; try { r = await fetch(base + (n ? encodeURIComponent(n) : ''), { method, body, redirect: 'error', headers: { Authorization: auth, ...headers }, signal: AbortSignal.timeout(60000) }) } catch { throw new Error('The server does not answer.') }
    if (r.ok || ok.includes(r.status)) return r
    throw new Error(r.status === 401 || r.status === 403 ? 'The server refused the name or password.' : r.status === 507 ? 'The server is full.' : `The server answered with error ${r.status}. Is this the WebDAV address?`)
  }
  return {
    async list() {
      const q = () => ask('PROPFIND', '', '<?xml version="1.0"?><propfind xmlns="DAV:"><prop><getetag/><getlastmodified/><getcontentlength/></prop></propfind>', { Depth: '1', 'Content-Type': 'application/xml' }, [404])
      let r = await q(); if (r.status === 404) { await ask('MKCOL'); r = await q() }
      if (r.status !== 207) throw new Error('This address is not a WebDAV server.')
      const one = (s, t) => (s.match(new RegExp(`<(?:[\\w-]+:)?${t}(?:\\s[^>]*)?>([^<]*)<`, 'i')) || [])[1] || ''
      return (await r.text()).split(/<(?:[\w-]+:)?response[\s>]/i).slice(1).map(s => { let n = ''; try { n = decodeURIComponent(one(s, 'href').trim().split('/').pop()) } catch {} return { name: n, size: +one(s, 'getcontentlength'), tag: one(s, 'getetag') + one(s, 'getlastmodified') + one(s, 'getcontentlength') } }).filter(x => shared(x.name) && !(x.size > MAX))
    },
    get: async n => Buffer.from(await (await ask('GET', n)).arrayBuffer()), put: async (n, d) => { await ask('PUT', n, d, { 'Content-Type': 'application/x-chess-pgn' }) }
  }
}

/** One round: fetch what others changed, merge, hand in our own files. `merge(kind, share)` runs the core on `dir`. */
async function round(at, dir, device, merge) {
  const inn = path.join(dir, 'in'), out = path.join(dir, 'out'); for (const d of [inn, out]) fs.mkdirSync(d, { recursive: true })
  const seenAt = path.join(dir, 'seen.json'); let seen = {}; try { seen = JSON.parse(fs.readFileSync(seenAt, 'utf8')) } catch {}
  const all = await at.list(), others = all.filter(f => !f.name.includes(`(${device})`)), next = {}; let n = { added: 0, removed: 0 }
  for (const f of others) { const p = path.join(inn, f.name); if (seen[f.name] !== f.tag || !f.tag || !fs.existsSync(p)) fs.writeFileSync(p, await at.get(f.name)); next[f.name] = f.tag }
  for (const f of fs.readdirSync(inn)) if (!(f in next)) fs.rmSync(path.join(inn, f))
  for (const kind of KINDS) {
    const name = `${kind} (${device}).pgn`, p = path.join(out, name), old = fs.existsSync(p) ? fs.readFileSync(p) : null, r = await merge(kind, name)
    if (!r) continue
    n.added += r.added; n.removed += r.removed; const d = fs.readFileSync(p)
    if (!old || !old.equals(d) || !all.some(f => f.name === name)) { try { await at.put(name, d) } catch (e) { fs.rmSync(p, { force: true }); throw e } }   // forgotten here, so that it is sent again
  }
  fs.writeFileSync(seenAt, JSON.stringify(next)); return n
}
module.exports = { places, folder, server, round }

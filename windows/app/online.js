// The Online Database: games of The Week in Chess, fetched issue by issue from the project's own site, and any PGN, ZIP or 7z the reader downloaded.
// The system's own tar opens ZIP and 7z files, on Windows (System32) and on the Mac.
const fs = require('fs'), path = require('path'), { spawn } = require('child_process')
const SITE = 'https://theweekinchess.com/', PART = 8 << 20
const tar = process.platform === 'win32' ? path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'tar.exe') : '/usr/bin/tar'
const fail = s => { throw new Error(s) }

/// The number of the newest issue.
async function newest(fetch, signal) {
  const r = await fetch(SITE + 'twic', { signal }); if (!r.ok) fail('The Week in Chess does not answer. Try again later.')
  const n = Math.max(0, ...[...(await r.text()).matchAll(/twic(\d+)g\.zip/g)].map(m => +m[1])); if (!n) fail('The Week in Chess has changed its page. Look for a new version of this app.')
  return n
}
/// Cuts a stream of PGN into files of about 8 MB, always between two games, and hands each to `use`.
async function parts(stream, dir, use) {
  let held = [], size = 0, k = 0
  const put = async b => { if (!b.length) return; const f = path.join(dir, `part${k++}.pgn`); await fs.promises.writeFile(f, b); try { await use(f) } finally { await fs.promises.rm(f, { force: true }) } }
  for await (const c of stream) {
    held.push(c); size += c.length; if (size < PART) continue
    const b = Buffer.concat(held), cut = b.lastIndexOf('\n[Event ') + 1
    if (cut > 0) { await put(b.subarray(0, cut)); held = [b.subarray(cut)]; size = b.length - cut } else { held = [b]; if (size > PART * 8) fail('This file does not look like a list of games.') }
  }
  await put(Buffer.concat(held))
}
/// The games in a file: a PGN as it is, an archive through tar.
async function read(file, dir, use, signal, onBytes = () => {}) {
  if (/\.pgn$/i.test(file)) { const s = fs.createReadStream(file, { signal }); s.on('data', c => onBytes(c.length)); s.pause(); return parts(s, dir, use) }
  const p = spawn(tar, ['-xOf', file], { signal, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] })
  const end = new Promise(y => { p.on('error', () => y(-1)); p.on('close', y) }); p.stderr.resume()
  await parts(p.stdout, dir, use)
  if (await end !== 0 && !signal?.aborted) fail('This file could not be unpacked. Unpack it yourself first (on Windows: right-click, Extract All), then add the PGN file.')
}
/// Fetches issues, the newest first, and gives each to `add(file, issue)`. One file at a time, so that the site is not pressed.
async function issues(list, dir, fetch, add, signal, progress) {
  for (const [i, n] of list.entries()) {
    signal.throwIfAborted(); progress(i / list.length)
    const r = await fetch(`${SITE}zips/twic${n}g.zip`, { signal }); if (r.status === 404) continue; if (!r.ok) fail('The download stopped. What has arrived is kept; try again later.')
    const f = path.join(dir, n + '.zip'); await fs.promises.writeFile(f, Buffer.from(await r.arrayBuffer()))
    try { await read(f, dir, p => add(p, n), signal); await add('', n) } finally { await fs.promises.rm(f, { force: true }) }
  }
}
module.exports = { tar, newest, read, issues, SITE }

// The first window: every database and training as an icon.
async function databaseWindow(arg) {
  let bases = [], place = pref('place', ''), sel = null, places = [], shown = []
  const side = h('div.card.side.col', { style: 'width:215px' }), grid = h('div.bases', { tabIndex: 0 }), stat = h('div.status'), view = () => pref('icons', 'Medium')
  const courses = () => [...new Set(bases.filter(b => b.folder).map(b => b.folder))].sort()
  const run = b => b.group ? go('group:' + b.group) : b.dir ? go('dir:' + b.path) : /^(exe|cbv|cbz)$/.test(b.kind) ? openPath(b.path) : b.kind === 'ctg' ? toast('Opening books open on the board, under Openings Book.') : A.openWindow('list', { db: b.path })
  // Folders of the user's own: names and the databases in them. The files stay where they are.
  const groups = () => pref('groups', {}), names = () => Object.keys(groups()).sort((a, b) => a.localeCompare(b, undefined, { numeric: true })), groupOf = p => names().find(n => groups()[n].includes(p)), here = () => place.startsWith('group:') ? place.slice(6) : null
  const put = (p, to) => { const g = Object.fromEntries(Object.entries(groups()).map(([n, l]) => [n, l.filter(x => x !== p)])); if (to != null) g[to] = [...g[to] || [], p]; setPref('groups', g) }
  const moveTo = async (p, to) => { put(p, to); await load() }
  async function nameGroup(old, p) {
    const n = await askText(old ? 'Rename Folder' : 'New Folder', old || '', 'Name'); if (!n || n === old) return
    if (Object.hasOwn(groups(), n)) return toast(`There is already a folder named “${n}”.`)
    const g = { ...groups() }; g[n] = old ? g[old] : []; if (old) delete g[old]; setPref('groups', g); if (p) put(p, n); if (old && here() === old) await go('group:' + n); else if (!p && !old && place) await go(''); else await load()
  }
  const groupMenu = n => [{ t: 'Open', i: 'open', f: () => go('group:' + n) }, { t: 'Rename…', i: 'edit', f: () => nameGroup(n) }, null, { t: 'Remove Folder, Keep Databases', i: 'trash', f: async () => { const g = { ...groups() }; delete g[n]; setPref('groups', g); if (here() === n) await go(''); else await load() } }]
  const takes = (el, n) => { el.addEventListener('dragover', e => { if (e.dataTransfer.types.includes('text/db')) { e.preventDefault(); el.classList.add('drop') } }); el.addEventListener('dragleave', () => el.classList.remove('drop')); el.addEventListener('drop', e => { el.classList.remove('drop'); const p = e.dataTransfer.getData('text/db'); if (p) { e.preventDefault(); attempt(() => moveTo(p, n)) } }); return el }
  const pic = b => b.group ? ['open', HUE.y] : b.dir ? ['open', HUE.o] : b.kind === 'exe' ? ['film', HUE.r] : b.kind === 'ctg' ? ['book', HUE.g] : /Repertoire$/.test(b.name) ? ['target', HUE.p] : b.own ? ['star', HUE.y] : ['db', HUE.b]
  async function go(p) { place = p; setPref('place', p); await load() }
  async function load() {
    const had = new Set(bases.map(b => b.path)); bases = await A.databases()
    if (here() != null && !Object.hasOwn(groups(), here())) { place = ''; setPref('place', '') }
    // What is opened, made or installed while a folder is open goes into that folder.
    if (here() != null && had.size) for (const b of bases) if (!had.has(b.path) && !groupOf(b.path)) put(b.path, here())
    shown = place.startsWith('dir:') ? await A.browse(place.slice(4)).catch(() => []) : place.startsWith('in:') ? bases.filter(b => b.folder === place.slice(3)) : here() != null ? bases.filter(b => groupOf(b.path) === here()) : [...names().map(n => ({ group: n, name: n, path: 'group:' + n })), ...bases.filter(b => !groupOf(b.path))]
    if (!shown.some(b => b.path === sel?.path)) sel = null; draw()
  }
  function draw() {
    const item = (t, i, p, c) => h('button', { className: place === p ? 'on' : '', onclick: () => attempt(() => go(p)) }, icon(i, c), h('span', { style: 'overflow:hidden;text-overflow:ellipsis;white-space:nowrap' }, t))
    side.replaceChildren(takes(item('My Databases', 'db', '', HUE.b), null), ...names().map(n => { const e = takes(item(n, 'open', 'group:' + n, HUE.y), n); e.style.paddingLeft = '26px'; e.oncontextmenu = v => { v.preventDefault(); menu(v.clientX, v.clientY, groupMenu(n)) }; return e }), h('small', 'TRAININGS'), ...courses().map(f => item(f.split(/[\\/]/).pop(), 'film', 'in:' + f, HUE.r)), !courses().length && h('div.dim.small', { style: 'padding:2px 10px' }, 'Install a DVD and it appears here.'), h('small', 'THIS COMPUTER'), ...places.map(([n, p]) => item(n, 'open', 'dir:' + p, HUE.o)))
    const up = place.startsWith('dir:') && place.slice(4).replace(/[\\/][^\\/]*[\\/]?$/, ''), big = { Huge: 1.7, Big: 1.3, Medium: 1, Small: .8, Details: 0 }[view()]
    const pickIt = b => { sel = b; grid.querySelectorAll('.sel').forEach(e => e.classList.remove('sel')); cards.get(b).classList.add('sel'); rechrome(); foot() }, cards = new Map()
    const mover = (b, x, y) => menu(x, y, [...names().filter(n => n !== groupOf(b.path)).map(n => ({ t: n, i: 'open', f: () => moveTo(b.path, n) })), { t: 'New Folder…', i: 'plus', f: () => nameGroup(null, b.path) }])
    const cxt = (b, x, y) => b.group ? groupMenu(b.group) : [{ t: 'Open', i: 'open', f: () => run(b) }, ...b.dir ? [] : [{ t: 'Show in Explorer', i: 'pc', f: () => A.reveal(b.path) }, ...place.startsWith('dir:') ? [] : [{ t: 'Move to Folder…', i: 'open', f: () => mover(b, x, y) }, ...groupOf(b.path) ? [{ t: 'Take Out of Folder', i: 'undo', f: () => moveTo(b.path, null) }] : [], null, { t: b.outside ? 'Remove from This List' : 'Move to Recycle Bin', i: 'trash', f: () => remove(b) }]]]
    grid.style.gridTemplateColumns = big ? `repeat(auto-fill,minmax(${158 * big}px,1fr))` : '1fr'; grid.style.gap = big ? '10px' : '1px'
    grid.replaceChildren(...(up ? [h('button.base', { style: big ? '' : 'min-height:0;flex-direction:row;padding:6px 12px', ondblclick: () => attempt(() => go('dir:' + (up.length < 3 && /:$/.test(up) ? up + '\\' : up || '/'))) }, icon('left'), 'Back')] : []), ...shown.map(b => {
      const c = h('button.base' + (b === sel ? '.sel' : ''), { style: big ? `min-height:${118 * big}px` : 'min-height:0;flex-direction:row;padding:6px 12px;text-align:left', title: b.path, onclick: () => pickIt(b), ondblclick: () => attempt(() => run(b)), onkeydown: e => e.key === 'Enter' && attempt(() => run(b)), oncontextmenu: e => { e.preventDefault(); pickIt(b); menu(e.clientX, e.clientY, cxt(b, e.clientX, e.clientY)) } }, icon(...pic(b)), h('span', b.name), !b.dir && b.size != null && h('small.dim', { style: big ? '' : 'margin-left:auto' }, size(b.size))); $('svg', c).style.cssText += `width:${big ? 40 * big : 18}px;height:${big ? 40 * big : 18}px;stroke-width:${big ? 1.3 : 1.8}`; if (b.group) takes(c, b.group); else if (!b.dir) { c.draggable = true; c.ondragstart = e => e.dataTransfer.setData('text/db', b.path) } cards.set(b, c); return c }))
    if (!shown.length && !up) grid.replaceChildren(h('div', { style: 'grid-column:1/-1' }, empty('db', place ? 'Nothing here yet' : 'Your databases go here', here() != null ? 'Drag a database onto this folder, or open one while you are here.' : 'Open a ChessBase database or a PGN file, or install a DVD or a download.', h('div.bar', { style: 'justify-content:center' }, btn('Open…', openAny), btn('Install a DVD…', installDVD, true)))))
    rechrome(); foot()
  }
  const foot = () => stat.replaceChildren(sel ? sel.group || sel.path : `${shown.length} ${shown.length === 1 ? 'item' : 'items'}`)
  async function remove(b) { if (await confirmBox(b.outside ? `Take “${b.name}” off this list?` : `Move “${b.name}” to the Recycle Bin?`, b.outside ? 'The file stays where it is.' : 'You can put it back from the Recycle Bin.', 'Remove')) { await A.removeDatabase(b.path); await load() } }
  const quick = [{ t: 'Open', i: 'open', f: openAny }, { t: 'Refresh', i: 'undo', f: load }]
  const file = () => [{ t: 'Open…', i: 'open', k: 'Ctrl O', f: openAny }, { t: 'New Database…', i: 'plus', k: 'Ctrl N', f: newDatabase }, { t: 'Install DVD or Download…', i: 'film', f: installDVD }, { t: 'Online Games…', i: 'globe', f: () => onlineGames() }, ...helpMenu]
  chrome('ChessAic Reader', quick, file, {
    Home: () => [['Database', [{ t: 'Open', i: 'open', c: 'o', big: true, f: openAny }, { t: 'New Database', i: 'plus', c: 'b', big: true, f: newDatabase }, { t: 'New Folder', i: 'open', c: 'y', big: true, f: () => nameGroup() }, { t: 'Database Builder', i: 'edit', c: 'y', big: true, f: () => builderDialog() }, { t: 'Online Database', i: 'db', c: 't', big: true, f: onlineDialog }, { t: 'Online Games', i: 'globe', c: 't', f: () => onlineGames() }, { t: 'Player Encyclopedia', i: 'user', c: 'p', f: () => A.openWindow('report', { what: 'players' }) }, { t: 'Share Between Computers', i: 'pc', c: 'b', f: cloudDialog }]],
      ['Trainings', [{ t: 'Install DVD or Download', i: 'film', c: 'r', big: true, f: installDVD }, { t: 'Show Contents', i: 'list', on: !!sel, f: () => run(sel) }, { t: 'Show in Explorer', i: 'pc', on: !!sel && !sel.group, f: () => A.reveal(sel.path) }, { t: 'Remove', i: 'trash', c: 'r', on: !!sel && !sel.group && !place.startsWith('dir:'), f: () => remove(sel) }]],
      ['Board', [{ t: 'Board', i: 'board', c: 'g', big: true, f: () => A.openWindow('board') }, { t: 'Load Last Game', i: 'redo', c: 'g', on: !!pref('lastGame'), f: () => A.openWindow('board', pref('lastGame')) }, { t: 'My Games', i: 'star', c: 'y', f: async () => A.openWindow('list', { db: await A.myGames() }) }]],
      ['Improve', [{ t: 'My Puzzles', i: 'target', c: 'g', big: true, f: () => A.openWindow('report', { what: 'puzzles' }) }, { t: 'My Progress', i: 'chart', c: 'b', f: () => A.openWindow('report', { what: 'progress' }) }, { t: 'Endgame Practice', i: 'cup', c: 'o', f: () => A.openWindow('board', { panel: 'Endgames' }) }, { t: 'Practice Opponents', i: 'user', c: 'g', m: levelItems }]],
      ['Preparation', [{ t: 'Ready-Made Repertoires', i: 'book', c: 'y', big: true, f: () => A.openWindow('report', { what: 'ready' }) }, { t: 'White Repertoire', i: 'target', c: 'p', f: () => A.openWindow('report', { what: 'repertoire', black: false }) }, { t: 'Black Repertoire', i: 'target', c: 'p', f: () => A.openWindow('report', { what: 'repertoire', black: true }) }]],
      ['Tools', [{ t: 'Engine Management', i: 'chip', c: 'p', f: engineDialog }, { t: 'Endgame Tables', i: 'db', c: 'p', f: tablesDialog }, { t: 'Options', i: 'gear', c: 'b', f: () => optionsDialog(draw) }]]],
    View: () => [['Icons', ['Huge', 'Big', 'Medium', 'Small', 'Details'].map(n => ({ t: n === 'Details' ? n : n + ' Icons', i: n === 'Details' ? 'list' : 'more', lit: view() === n, f: () => { setPref('icons', n); draw() } }))], ['Window', [{ t: 'Refresh', i: 'undo', f: load }, { t: 'Full Screen', i: 'full', f: () => A.fullScreen() }, { t: 'Appearance', i: 'sun', c: 'y', m: () => [['system', 'Same as Windows'], ['light', 'Light'], ['dark', 'Dark']].map(([v, t]) => ({ t, f: () => A.appearance(v) })) }]]]
  })
  const home = simpleHome(), full = h('div.main', side, splitter('side', side), h('div.card.grow', grid)), look = () => { home.hidden = !pref('simple', false); full.hidden = stat.hidden = !home.hidden }; $('#app').append(home, full, stat); look(); addEventListener('simple', look)
  places = await A.places(); await load(); on('library', load); on('changed', load); on('open', l => attempt(async () => { for (const p of l) await openPath(p) }))
  addEventListener('keydown', e => { const k = e.key.toLowerCase(); if (e.ctrlKey && k === 'o') attempt(openAny); else if (e.ctrlKey && k === 'n') attempt(newDatabase); else if (e.key === 'F11') A.fullScreen(); else if (e.key === 'F5') attempt(load); else return; e.preventDefault() })
  for (const p of arg.open || []) await attempt(() => openPath(p))
  if (!pref('toured', false)) attempt(tour); setTimeout(syncOnline, 8000); setInterval(syncOnline, 18e5)
  if (pref('autoUpdate', true)) setTimeout(() => A.autoUpdate(), 15000)
}

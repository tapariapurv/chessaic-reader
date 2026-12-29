// Chess rules for the demo window. Check it with: node chess.js
const GAMES = [
  ['Morphy, Paul', 'Duke Karl / Count Isouard', 'Paris Opera', 1858, '1-0', 'e4 e5 Nf3 d6 d4 Bg4 dxe5 Bxf3 Qxf3 dxe5 Bc4 Nf6 Qb3 Qe7 Nc3 c6 Bg5 b5 Nxb5 cxb5 Bxb5+ Nbd7 O-O-O Rd8 Rxd7 Rxd7 Rd1 Qe6 Bxd7+ Nxd7 Qb8+ Nxb8 Rd8#'],
  ['Anderssen, Adolf', 'Kieseritzky, Lionel', 'London', 1851, '1-0', 'e4 e5 f4 exf4 Bc4 Qh4+ Kf1 b5 Bxb5 Nf6 Nf3 Qh6 d3 Nh5 Nh4 Qg5 Nf5 c6 g4 Nf6 Rg1 cxb5 h4 Qg6 h5 Qg5 Qf3 Ng8 Bxf4 Qf6 Nc3 Bc5 Nd5 Qxb2 Bd6 Bxg1 e5 Qxa1+ Ke2 Na6 Nxg7+ Kd8 Qf6+ Nxf6 Be7#'],
  ['Anderssen, Adolf', 'Dufresne, Jean', 'Berlin', 1852, '1-0', 'e4 e5 Nf3 Nc6 Bc4 Bc5 b4 Bxb4 c3 Ba5 d4 exd4 O-O d3 Qb3 Qf6 e5 Qg6 Re1 Nge7 Ba3 b5 Qxb5 Rb8 Qa4 Bb6 Nbd2 Bb7 Ne4 Qf5 Bxd3 Qh5 Nf6+ gxf6 exf6 Rg8 Rad1 Qxf3 Rxe7+ Nxe7 Qxd7+ Kxd7 Bf5+ Ke8 Bd7+ Kf8 Bxe7#'],
  ['Reti, Richard', 'Tartakower, Savielly', 'Vienna', 1910, '1-0', 'e4 c6 d4 d5 Nc3 dxe4 Nxe4 Nf6 Qd3 e5 dxe5 Qa5+ Bd2 Qxe5 O-O-O Nxe4 Qd8+ Kxd8 Bg5+ Kc7 Bd8#'],
];
const Chess = (() => {
  // A position: b = 64 squares from a8, w = White to move, c = castling rights, e = en passant square.
  const start = () => ({ b: [...'rnbqkbnrpppppppp' + '.'.repeat(32) + 'PPPPPPPPRNBQKBNR'], w: true, c: 'KQkq', e: -1 });
  const white = p => p < 'a', name = s => 'abcdefgh'[s & 7] + (8 - (s >> 3));
  const line = { b: [[1, 1], [1, -1], [-1, 1], [-1, -1]], r: [[1, 0], [-1, 0], [0, 1], [0, -1]] };
  line.q = line.k = [...line.b, ...line.r];
  line.n = [[1, 2], [2, 1], [-1, 2], [-2, 1], [1, -2], [2, -1], [-1, -2], [-2, -1]];
  const go = (s, [x, y]) => { const f = (s & 7) + x, r = (s >> 3) + y; return f < 0 || f > 7 || r < 0 || r > 7 ? -1 : r * 8 + f; };
  function hit(b, s, byWhite) {
    for (const k of 'nkbrq') for (const d of line[k]) {
      let t = go(s, d);
      while (t >= 0 && b[t] == '.' && !'nk'.includes(k)) t = go(t, d);
      if (t >= 0 && b[t].toLowerCase() == k && white(b[t]) == byWhite) return true;
    }
    return [-1, 1].some(x => { const t = go(s, [x, byWhite ? 1 : -1]); return t >= 0 && b[t] == (byWhite ? 'P' : 'p'); });
  }
  const check = p => hit(p.b, p.b.indexOf(p.w ? 'K' : 'k'), !p.w);
  function play(p, [a, z, up]) {
    const b = [...p.b], m = b[a], pawn = /p/i.test(m);
    b[z] = up ? (p.w ? up : up.toLowerCase()) : m; b[a] = '.';
    if (pawn && z == p.e) b[z + (p.w ? 8 : -8)] = '.';
    if (/k/i.test(m) && Math.abs(a - z) == 2) { const r = z > a ? z + 1 : z - 2; b[(a + z) / 2] = b[r]; b[r] = '.'; }
    const gone = { 60: /[KQ]/g, 4: /[kq]/g, 63: /K/, 56: /Q/, 7: /k/, 0: /q/ };
    let c = p.c; for (const s of [a, z]) if (gone[s]) c = c.replace(gone[s], '');
    return { b, w: !p.w, c, e: pawn && Math.abs(a - z) == 16 ? (a + z) / 2 : -1 };
  }
  function moves(p) {
    const out = [];
    p.b.forEach((m, a) => {
      if (m == '.' || white(m) != p.w) return;
      const k = m.toLowerCase(), add = z => out.push([a, z]);
      if (k == 'p') {
        const y = p.w ? -1 : 1, one = go(a, [0, y]), put = z => z < 8 || z > 55 ? [...'QRBN'].forEach(u => out.push([a, z, u])) : add(z);
        if (p.b[one] == '.') { put(one); if (a >> 3 == (p.w ? 6 : 1) && p.b[one + 8 * y] == '.') add(one + 8 * y); }
        for (const x of [-1, 1]) { const z = go(a, [x, y]); if (z >= 0 && (z == p.e || p.b[z] != '.' && white(p.b[z]) != p.w)) put(z); }
        return;
      }
      for (const d of line[k]) for (let z = go(a, d); z >= 0; z = go(z, d)) {
        if (p.b[z] == '.' || white(p.b[z]) != p.w) add(z);
        if (p.b[z] != '.' || 'nk'.includes(k)) break;
      }
      if (k == 'k' && !check(p)) for (const [r, x, free] of [['k', 1, [1, 2]], ['q', -1, [-1, -2, -3]]])
        if (p.c.includes(p.w ? r.toUpperCase() : r) && free.every(i => p.b[a + i] == '.') && !hit(p.b, a + x, !p.w)) add(a + 2 * x);
    });
    return out.filter(m => !check({ ...play(p, m), w: p.w }));
  }
  function san(p, m) {
    const [a, z, up] = m, k = p.b[a].toUpperCase(), q = play(p, m), takes = p.b[z] != '.' || k == 'P' && z == p.e;
    let s;
    if (k == 'K' && Math.abs(a - z) == 2) s = z > a ? 'O-O' : 'O-O-O';
    else if (k == 'P') s = (takes ? name(a)[0] + 'x' : '') + name(z) + (up ? '=' + up : '');
    else {
      const twin = moves(p).filter(n => n[1] == z && n[0] != a && p.b[n[0]] == p.b[a]).map(n => n[0]);
      const by = !twin.length ? '' : twin.every(t => (t & 7) != (a & 7)) ? name(a)[0] : twin.every(t => t >> 3 != a >> 3) ? name(a)[1] : name(a);
      s = k + by + (takes ? 'x' : '') + name(z);
    }
    return s + (check(q) ? moves(q).length ? '+' : '#' : '');
  }
  const read = (p, s) => moves(p).find(m => san(p, m) == s);
  return { start, play, moves, san, read };
})();
if (typeof module != 'undefined' && require.main === module) {
  const assert = require('assert');
  for (const g of GAMES) {
    let p = Chess.start();
    for (const s of g[5].split(' ')) { const m = Chess.read(p, s); assert(m, `${g[2]} ${g[3]}: ${s}`); p = Chess.play(p, m); }
    assert.equal(Chess.moves(p).length, 0, g[2]);
  }
  const count = (p, d) => d ? Chess.moves(p).reduce((n, m) => n + count(Chess.play(p, m), d - 1), 0) : 1;
  assert.equal(count(Chess.start(), 3), 8902);
  // "Kiwipete": castling, en passant, pins and promotions in one position.
  const kiwi = { b: [...'r...k..rp.ppqpb.bn..pnp....PN....p..P.....N..Q.pPPPBBPPPR...K..R'], w: true, c: 'KQkq', e: -1 };
  assert.equal(count(kiwi, 3), 97862);
  console.log('chess rules ok');
}

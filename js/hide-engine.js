// Nicklas sucht – Karte, Nicklas' Runde und Sichtkegel (ohne Anzeige).
// Beide Handys bauen aus derselben Zufallszahl (seed) genau dieselbe Karte, dieselben verschwindenden
// Hindernisse, dieselben Truhen und dieselbe Runde von Nicklas. Nicklas reagiert nicht auf die Spieler.
// Koordinaten in Kästchen: Kästchen (c, r) reicht von x = c bis c + 1 und von y = r bis r + 1 (y zeigt nach unten).
// Winkel: 0 = nach rechts, π/2 = nach unten.

export const COLS = 11;
export const ROWS = 15;
export const LIMIT = 180;               // nach 3 Minuten ist Schluss (unentschieden)
export const RAMP_START = 20;           // ab 0:20 wird Nicklas alle RAMP_EVERY Sekunden ein Stück schneller …
export const RAMP_EVERY = 10;
export const RAMP_STEPS = 16;           // … in 16 Stufen bis doppelt so schnell (ab 2:50)
export const CONE_R = 5;                // so weit reicht der Lichtkegel (Kästchen)
export const CONE_HALF = (35 * Math.PI) / 180;   // halber Öffnungswinkel (zusammen 70°)
export const STEP = 0.2;                // so lange braucht man für ein Kästchen (s)
export const TURBO_STEP = 0.12;         // … mit Turbo
export const DURATION = { turbo: 3, cloak: 4, freeze: 2, swap: 4, fog: 3, spot: 3 };
// Inhalt der Truhen: turbo und cloak wirken auf einen selbst, freeze/swap/fog auf den Gegner,
// spot (Rampenlicht) auf beide
export const KINDS = ['turbo', 'cloak', 'freeze', 'swap', 'fog', 'spot'];
export const SELF_KINDS = ['turbo', 'cloak'];
export const START = { c: 5, r: 14 };   // hier starten beide Spieler (auf demselben Platz)
export const NICK_START = { c: 5, r: 0 };
export const REMOVE_EVERY = 10;         // alle 10 s verschwinden 2–3 Hindernisse …
export const BLINK = 3;                 // … nachdem sie 3 s lang geblinkt haben
export const MIN_KEEP = 10;             // so viele Hindernisse bleiben immer stehen
export const CHEST_START = 4;           // so viele Truhen liegen am Anfang da
export const CHEST_EVERY = 15;          // danach alle 15 s eine neue …
export const CHEST_MAX = 6;             // … aber höchstens 6 gleichzeitig
export const SPOT_PART = 1 / 3;         // Rampenlicht: so viele Hindernisse schützen nicht mehr
const OBSTACLES = 46;                   // Hindernisse am Anfang
const SPEED = 2;                        // Nicklas am Anfang: Kästchen pro Sekunde (mal Tempo, also bis 4)
const FLIPS = [0.12, 0.6];              // so oft dreht sich Nicklas unterwegs blitzschnell um (je Sekunde, bei Tempo 1 / 2)
const SEE_EPS = 0.03;                   // Hindernisse sind für den Blick minimal kleiner als ihr Kästchen
export const TYPES = ['korb', 'kiste', 'gras'];   // Strandkorb, Bierkiste, Dünengras

// Zufallszahlen aus einem Startwert (immer dieselbe Folge)
export function rng(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6D2B79F5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export const inside = (c, r) => c >= 0 && c < COLS && r >= 0 && r < ROWS;
const idx = (c, r) => r * COLS + c;
const N4 = [[1, 0], [0, 1], [-1, 0], [0, -1]];

// Wann Truhe Nr. id auftaucht (s): 0–3 gleich am Anfang, dann alle 15 s eine (muss zur Datenbank passen)
export const chestTime = (id) => (id < CHEST_START ? 0 : (id - CHEST_START + 1) * CHEST_EVERY);

// ---------------------------------------------------------------------
// Karte bauen
// obst:     [{ id, c, r, k (Art), gone (Zeitpunkt des Verschwindens, Infinity = bleibt) }]
// grid:     Kästchen -> Nummer des Hindernisses (oder -1)
// removals: [{ t, ids }] – wann welche Hindernisse verschwinden (vorher blinken sie BLINK Sekunden)
// chests:   [{ id, c, r, k (Inhalt), t (taucht auf) }]
// steg:     Kästchen mit Holzsteg (nur Deko, man kann darüber laufen)
// keys:     Nicklas' Runde als Stützpunkte { t, x, y, a } – dazwischen wird gleichmäßig weitergerechnet
// bottle:   { t, c, r } – nur wenn es in diesem Spiel eine Bierflasche gibt (opts.bottle)
// ---------------------------------------------------------------------
export function makeMap(seed, opts = {}) {
  const r = rng(seed);
  const pick = (arr) => arr[Math.floor(r() * arr.length)];
  const grid = new Int16Array(COLS * ROWS).fill(-1);
  const obst = [];

  // Start der Spieler und von Nicklas bleiben frei (jeweils mit allen Nachbarn)
  const reserved = new Set();
  for (const s of [START, NICK_START]) {
    for (let dc = -1; dc <= 1; dc++) for (let dr = -1; dr <= 1; dr++) {
      if (inside(s.c + dc, s.r + dr)) reserved.add(idx(s.c + dc, s.r + dr));
    }
  }
  // Hindernisse in kleinen Gruppen (einzeln, zu zweit, über Eck) – alle freien Kästchen bleiben verbunden
  const connected = () => {
    const seen = new Uint8Array(COLS * ROWS);
    const queue = [idx(START.c, START.r)];
    seen[queue[0]] = 1;
    let n = 0;
    while (queue.length) {
      const i = queue.pop();
      n++;
      const c = i % COLS, rr = (i - c) / COLS;
      for (const [dc, dr] of N4) {
        const nc = c + dc, nr = rr + dr;
        if (!inside(nc, nr)) continue;
        const j = idx(nc, nr);
        if (seen[j] || grid[j] >= 0) continue;
        seen[j] = 1;
        queue.push(j);
      }
    }
    return n === COLS * ROWS - obst.length;
  };
  for (let tries = 0; obst.length < OBSTACLES && tries < 3000; tries++) {
    const c0 = Math.floor(r() * COLS), r0 = Math.floor(r() * ROWS);
    const shape = r();
    const k = pick(TYPES);
    let cells;
    if (shape < 0.42) cells = [[c0, r0]];
    else if (shape < 0.84) cells = r() < 0.5 ? [[c0, r0], [c0 + 1, r0]] : [[c0, r0], [c0, r0 + 1]];
    else {
      const sx = r() < 0.5 ? 1 : -1, sy = r() < 0.5 ? 1 : -1;
      cells = [[c0, r0], [c0 + sx, r0], [c0, r0 + sy]];
    }
    if (obst.length + cells.length > OBSTACLES) continue;
    if (!cells.every(([c, rr]) => inside(c, rr) && !reserved.has(idx(c, rr)) && grid[idx(c, rr)] < 0)) continue;
    // nicht direkt an eine andere Gruppe anbauen (sonst entstehen lange Mauern ohne Durchgang)
    const touch = cells.some(([c, rr]) => N4.some(([dc, dr]) => {
      const nc = c + dc, nr = rr + dr;
      return inside(nc, nr) && grid[idx(nc, nr)] >= 0 && !cells.some(([x, y]) => x === nc && y === nr);
    }));
    if (touch && r() < 0.8) continue;
    const added = [];
    for (const [c, rr] of cells) {
      const o = { id: obst.length, c, r: rr, k, gone: Infinity };
      obst.push(o);
      grid[idx(c, rr)] = o.id;
      added.push(o);
    }
    if (!connected()) {
      for (const o of added) grid[idx(o.c, o.r)] = -1;
      obst.length -= added.length;
    }
  }

  // Holzstege (Deko): ein Strandaufgang vom unteren Rand und ein Steg quer
  const steg = new Set();
  const lay = (c, rr, dc, dr, len) => {
    for (let i = 0; i < len; i++, c += dc, rr += dr) {
      if (!inside(c, rr) || grid[idx(c, rr)] >= 0) break;
      steg.add(idx(c, rr));
    }
  };
  lay(START.c, ROWS - 1, 0, -1, 3 + Math.floor(r() * 3));
  {
    const rr = 3 + Math.floor(r() * (ROWS - 8)), c = Math.floor(r() * (COLS - 4));
    lay(c, rr, 1, 0, 3 + Math.floor(r() * 3));
  }

  // Wann welche Hindernisse verschwinden
  const removals = [];
  const alive = obst.map((o) => o.id);
  for (let t = REMOVE_EVERY; t < LIMIT; t += REMOVE_EVERY) {
    const k = Math.min(r() < 0.5 ? 2 : 3, alive.length - MIN_KEEP);
    if (k <= 0) break;
    const ids = [];
    for (let i = 0; i < k; i++) {
      const j = Math.floor(r() * alive.length);
      ids.push(alive[j]);
      alive.splice(j, 1);
    }
    for (const id of ids) obst[id].gone = t;
    removals.push({ t, ids });
  }

  // Truhen: auf Kästchen, die von Anfang an frei sind, nicht zu nah am Start und nicht zu nah beieinander
  const free0 = [];
  for (let rr = 0; rr < ROWS; rr++) for (let c = 0; c < COLS; c++) {
    if (grid[idx(c, rr)] >= 0) continue;
    if (Math.max(Math.abs(c - START.c), Math.abs(rr - START.r)) < 3) continue;
    if (Math.max(Math.abs(c - NICK_START.c), Math.abs(rr - NICK_START.r)) < 2) continue;
    free0.push([c, rr]);
  }
  const chests = [];
  for (let id = 0; chestTime(id) < LIMIT; id++) {
    let best = null;
    for (let tries = 0; tries < 24; tries++) {
      const [c, rr] = pick(free0);
      if (chests.some((x) => x.c === c && x.r === rr)) continue;
      best = [c, rr];
      if (chests.slice(-4).every((x) => Math.abs(x.c - c) + Math.abs(x.r - rr) >= 4)) break;
    }
    if (!best) best = pick(free0);
    chests.push({ id, c: best[0], r: best[1], k: pick(KINDS), t: chestTime(id) });
  }

  const map = { seed, grid, obst, removals, chests, steg, keys: null, walk: null, bottle: null };
  const plan = makePlan(r, map);
  map.keys = plan.keys;
  map.walk = plan.walk;

  // Bierflasche: nach 20–40 s 2–3 Kästchen hinter Nicklas, während Nicklas gerade davonläuft.
  // Wird immer ausgerechnet (gleiche Zufallszahlen mit und ohne Flasche), aber nur mit opts.bottle gezeigt.
  const bt = 20 + r() * 20;
  const back = r() < 0.5 ? 2 : 3;
  const w = plan.walk;
  // erster passender Moment zwischen from und to (s)
  const find = (from, to) => {
    for (let j = back; j < w.length; j++) {
      if (w[j].t < from || w[j].t > to) continue;
      const b = w[j - back];
      if (b.seg !== w[j].seg) continue;
      if ((b.c === START.c && b.r === START.r) || chests.some((x) => x.c === b.c && x.r === b.r)) continue;
      return { t: w[j].t, c: b.c, r: b.r };
    }
    return null;
  };
  // möglichst ab der gewürfelten Zeit, sonst irgendwann zwischen 20 und 40 s (nur im Notfall später)
  const bottle = find(bt, 40) || find(20, 40) || find(20, LIMIT - 20);
  map.bottle = opts.bottle ? bottle : null;
  return map;
}

// ---------------------------------------------------------------------
// Hindernisse
// ---------------------------------------------------------------------
export const present = (o, t) => o.gone > t;
export const blinking = (o, t) => t >= o.gone - BLINK && t < o.gone;
export function obstacleAt(map, c, r, t) {
  if (!inside(c, r)) return null;
  const id = map.grid[idx(c, r)];
  return id >= 0 && present(map.obst[id], t) ? map.obst[id] : null;
}
// Kann man (oder Nicklas) zur Zeit t auf dieses Kästchen?
export const canEnter = (map, c, r, t) => inside(c, r) && !obstacleAt(map, c, r, t);
export const aliveCount = (map, t) => map.obst.reduce((n, o) => n + (present(o, t) ? 1 : 0), 0);

// Rampenlicht aus Truhe Nr. id, geöffnet zur Zeit at: diese Hindernisse schützen 3 s lang keinen
// (ein Drittel der Hindernisse, die dann noch stehen – auf beiden Handys dieselben)
export function spotIds(map, id, at) {
  const alive = map.obst.filter((o) => present(o, at)).map((o) => o.id);
  const r = rng((map.seed ^ Math.imul(id + 1, 0x9E3779B1)) >>> 0);
  const n = Math.round(alive.length * SPOT_PART);
  const out = new Set();
  while (out.size < n && alive.length) {
    const j = Math.floor(r() * alive.length);
    out.add(alive[j]);
    alive.splice(j, 1);
  }
  return out;
}

// Truhen, die zur Zeit t auf der Karte liegen. taken: Map Truhe -> Zeitpunkt (s), zu dem sie geöffnet wurde.
// Eine neue Truhe kommt nur dazu, wenn gerade weniger als CHEST_MAX daliegen – sonst fällt sie aus.
export function chestsAt(map, t, taken) {
  const on = [];
  const gone = (id, at) => taken.has(id) && taken.get(id) <= at;
  for (const ch of map.chests) {
    if (ch.t > t) break;
    if (on.filter((x) => !gone(x.id, ch.t)).length >= CHEST_MAX) continue;
    on.push(ch);
  }
  return on.filter((x) => !gone(x.id, t));
}

// ---------------------------------------------------------------------
// Nicklas' Runde
// ---------------------------------------------------------------------
// Abstände auf freien Kästchen (zur Zeit t) von (c, r) aus
function bfs(map, c, r, t) {
  const dist = new Int16Array(COLS * ROWS).fill(-1);
  const q = [idx(c, r)];
  dist[q[0]] = 0;
  for (let h = 0; h < q.length; h++) {
    const i = q[h];
    const x = i % COLS, y = (i - x) / COLS;
    for (const [dc, dr] of N4) {
      const nc = x + dc, nr = y + dr;
      if (!canEnter(map, nc, nr, t)) continue;
      const j = idx(nc, nr);
      if (dist[j] >= 0) continue;
      dist[j] = dist[i] + 1;
      q.push(j);
    }
  }
  return dist;
}

// Kürzester Weg von a nach b – möglichst geradeaus (wenige Ecken)
function path(map, r, a, b, t) {
  const dist = bfs(map, b.c, b.r, t);
  if (dist[idx(a.c, a.r)] < 0) return [];
  const out = [];
  let c = a.c, rr = a.r, dir = null;
  while (c !== b.c || rr !== b.r) {
    const d = dist[idx(c, rr)];
    const ok = N4.filter(([dc, dr]) => inside(c + dc, rr + dr) && dist[idx(c + dc, rr + dr)] === d - 1);
    let n = dir && ok.find(([dc, dr]) => dc === dir[0] && dr === dir[1]);
    if (!n) n = ok[Math.floor(r() * ok.length)];
    dir = n;
    c += n[0];
    rr += n[1];
    out.push({ c, r: rr });
  }
  return out;
}

const TAU = Math.PI * 2;
// gleichwertigen Winkel zu want nehmen, der am nächsten an a liegt (keine unnötigen Umdrehungen)
function nearest(a, want) {
  let d = (want - a) % TAU;
  if (d > Math.PI) d -= TAU;
  if (d < -Math.PI) d += TAU;
  return a + d;
}

function makePlan(r, map) {
  const keys = [];
  const walk = [];   // { t, c, r, seg } – jedes erreichte Kästchen (seg: ein Wegstück ohne Umdrehen)
  let t = 0, c = NICK_START.c, rr = NICK_START.r, a = Math.PI / 2, seg = 0;
  const key = () => keys.push({ t, x: c + 0.5, y: rr + 0.5, a });
  const rot = (to, dur) => { t += dur; a = to; key(); };
  const hold = (dur) => { t += dur; key(); };
  // blitzschnell umdrehen, kurz zurückschauen und wieder zurückdrehen (je schneller Nicklas, desto flotter)
  const flip = (k) => {
    const a0 = a;
    rot(a + (r() < 0.5 ? Math.PI : -Math.PI), 0.13 / k);
    hold((0.55 + r() * 0.7) / k);
    rot(a0, 0.2 / k);
    seg++;
  };
  key();
  walk.push({ t, c, r: rr, seg });
  let first = true;
  while (t < LIMIT + 10) {
    // Ziel: irgendwo 5–16 Kästchen entfernt (am Anfang in der oberen Hälfte, weg vom Start der Spieler)
    const dist = bfs(map, c, rr, t);
    const cand = [];
    for (let i = 0; i < dist.length; i++) {
      if (dist[i] < 5 || dist[i] > 16) continue;
      if (first && Math.floor(i / COLS) > 7) continue;
      cand.push(i);
    }
    if (!cand.length) { hold(0.5); continue; }
    const goal = cand[Math.floor(r() * cand.length)];
    const way = path(map, r, { c, r: rr }, { c: goal % COLS, r: Math.floor(goal / COLS) }, t);
    seg++;
    for (const n of way) {
      let k = tempoAt(t);
      const want = nearest(a, Math.atan2(n.r - rr, n.c - c));
      if (Math.abs(want - a) > 1e-9) rot(want, (Math.abs(want - a) / (Math.PI / 2)) * (0.15 / k));
      if (t > 4 && r() < flipChance(k)) flip(k);
      k = tempoAt(t);
      t += 1 / (SPEED * k);
      c = n.c;
      rr = n.r;
      key();
      walk.push({ t, c, r: rr, seg });
    }
    // am Ziel: umschauen (nach links und rechts), blitzschnell umdrehen oder gleich weiter
    // (je schneller Nicklas, desto eher umdrehen statt kurz stehen bleiben)
    const k = tempoAt(t);
    const roll = r();
    if (roll < 0.62) {
      const amp = ((50 + r() * 40) * Math.PI) / 180, s = r() < 0.5 ? 1 : -1, base = a, w = 2.3 * k;
      rot(base + s * amp, amp / w);
      hold(0.25 / k);
      rot(base - s * amp, (2 * amp) / w);
      hold(0.25 / k);
      rot(base, amp / w);
    } else if (roll < 0.82 + 0.18 * (k - 1)) flip(k);
    else hold(0.2);
    first = false;
  }
  return { keys, walk };
}

// Wo Nicklas zur Zeit t ist und wohin der Kegel zeigt: { x, y, a }
export function nicklasAt(map, t) {
  const k = map.keys;
  if (t <= k[0].t) return { x: k[0].x, y: k[0].y, a: k[0].a };
  let lo = 0, hi = k.length - 1;
  if (t >= k[hi].t) return { x: k[hi].x, y: k[hi].y, a: k[hi].a };
  while (hi - lo > 1) {
    const mid = (lo + hi) >> 1;
    if (k[mid].t <= t) lo = mid; else hi = mid;
  }
  const A = k[lo], B = k[hi];
  const f = B.t > A.t ? (t - A.t) / (B.t - A.t) : 1;
  return { x: A.x + (B.x - A.x) * f, y: A.y + (B.y - A.y) * f, a: A.a + (B.a - A.a) * f };
}

// Tempo von Nicklas zur Zeit t: 1 bis 0:20, dann alle 10 s ein Sechzehntel mehr, ab 2:50 doppelt so schnell (2)
export const rampStep = (t) => (t < RAMP_START ? 0 : Math.min(RAMP_STEPS, Math.floor((t - RAMP_START) / RAMP_EVERY) + 1));
export const tempoAt = (t) => 1 + rampStep(t) / RAMP_STEPS;
// Chance je Kästchen, dass sich Nicklas blitzschnell umdreht: je Sekunde von 0,12 (Tempo 1) bis 0,6 (Tempo 2)
const flipChance = (k) => (FLIPS[0] + (FLIPS[1] - FLIPS[0]) * (k - 1)) / (SPEED * k);

// ---------------------------------------------------------------------
// Sichtkegel
// ---------------------------------------------------------------------
// Schneidet die Strecke (ax, ay) -> (bx, by) das Rechteck?
function segHitsBox(ax, ay, bx, by, x0, y0, x1, y1) {
  let lo = 0, hi = 1;
  const dx = bx - ax, dy = by - ay;
  if (Math.abs(dx) < 1e-12) { if (ax < x0 || ax > x1) return false; }
  else {
    let u = (x0 - ax) / dx, v = (x1 - ax) / dx;
    if (u > v) [u, v] = [v, u];
    lo = Math.max(lo, u);
    hi = Math.min(hi, v);
    if (lo > hi) return false;
  }
  if (Math.abs(dy) < 1e-12) { if (ay < y0 || ay > y1) return false; }
  else {
    let u = (y0 - ay) / dy, v = (y1 - ay) / dy;
    if (u > v) [u, v] = [v, u];
    lo = Math.max(lo, u);
    hi = Math.min(hi, v);
    if (lo > hi) return false;
  }
  return true;
}

// Steht zwischen Nicklas und dem Punkt ein Hindernis? see: Hindernisse, die gerade nicht schützen (Rampenlicht)
export function blocked(map, ax, ay, bx, by, t, see) {
  const c0 = Math.max(0, Math.floor(Math.min(ax, bx))), c1 = Math.min(COLS - 1, Math.floor(Math.max(ax, bx)));
  const r0 = Math.max(0, Math.floor(Math.min(ay, by))), r1 = Math.min(ROWS - 1, Math.floor(Math.max(ay, by)));
  for (let rr = r0; rr <= r1; rr++) for (let c = c0; c <= c1; c++) {
    const o = obstacleAt(map, c, rr, t);
    if (!o || (see && see.has(o.id))) continue;
    if (segHitsBox(ax, ay, bx, by, c + SEE_EPS, rr + SEE_EPS, c + 1 - SEE_EPS, rr + 1 - SEE_EPS)) return true;
  }
  return false;
}

// Sieht Nicklas (nk = nicklasAt) die Mitte von Kästchen (c, r)?
export function seen(map, nk, c, r, t, see) {
  const px = c + 0.5, py = r + 0.5;
  const dx = px - nk.x, dy = py - nk.y;
  const d2 = dx * dx + dy * dy;
  if (d2 > CONE_R * CONE_R) return false;
  if (d2 < 0.35 * 0.35) return true;   // direkt auf Nicklas' Platz
  let da = (Math.atan2(dy, dx) - nk.a) % TAU;
  if (da > Math.PI) da -= TAU;
  if (da < -Math.PI) da += TAU;
  if (Math.abs(da) > CONE_HALF) return false;
  return !blocked(map, nk.x, nk.y, px, py, t, see);
}

// Wie weit reicht ein Lichtstrahl in Richtung ang (für das Zeichnen des Kegels)
export function rayLen(map, x, y, ang, maxD, t, see) {
  const dx = Math.cos(ang), dy = Math.sin(ang);
  let cx = Math.floor(x), cy = Math.floor(y);
  const sx = dx > 0 ? 1 : -1, sy = dy > 0 ? 1 : -1;
  const tdx = Math.abs(dx) > 1e-12 ? 1 / Math.abs(dx) : Infinity;
  const tdy = Math.abs(dy) > 1e-12 ? 1 / Math.abs(dy) : Infinity;
  let tx = Math.abs(dx) > 1e-12 ? (dx > 0 ? cx + 1 - x : x - cx) * tdx : Infinity;
  let ty = Math.abs(dy) > 1e-12 ? (dy > 0 ? cy + 1 - y : y - cy) * tdy : Infinity;
  for (;;) {
    let d;
    if (tx < ty) { d = tx; tx += tdx; cx += sx; } else { d = ty; ty += tdy; cy += sy; }
    if (d >= maxD) return maxD;
    if (!inside(cx, cy)) return d;
    const o = obstacleAt(map, cx, cy, t);
    if (o && !(see && see.has(o.id))) return d;
  }
}

// ---------------------------------------------------------------------
// Spielfigur: läuft Kästchen für Kästchen
// ---------------------------------------------------------------------
export const DIRS = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0] };
const REVERSE = { up: 'down', down: 'up', left: 'right', right: 'left' };

export function newPlayer(c = START.c, r = START.r) {
  return {
    c, r, fc: c, fr: r, s0: -1, d: 0, moving: false, end: null,
    until: { turbo: -1, cloak: -1, freeze: -1, swap: -1, fog: -1 },
    steps: [],   // { t, fc, fr, c, r, d } – für die Zeitlupe am Ende
  };
}

// Auf welchem Kästchen steht die Figur zur Zeit t? (bei einem Schritt ab der Hälfte schon auf dem neuen)
export function tileOf(p, t) {
  return p.moving && t - p.s0 < p.d / 2 ? { c: p.fc, r: p.fr } : { c: p.c, r: p.r };
}

// Wo die Figur zur Zeit t gezeichnet wird (gleitet zwischen zwei Kästchen)
export function posOf(p, t) {
  if (!p.moving || t >= p.s0 + p.d) return { x: p.c + 0.5, y: p.r + 0.5 };
  const f = Math.max(0, (t - p.s0) / p.d);
  return { x: p.fc + 0.5 + (p.c - p.fc) * f, y: p.fr + 0.5 + (p.r - p.fr) * f };
}

// Einen Rechenschritt: Schritt fertig? Neuen Schritt in Richtung dir anfangen?
// Ergebnis: 'step' (neuer Schritt), 'bump' (Hindernis/Rand im Weg) oder null
export function update(p, map, t, dir) {
  if (p.moving && t >= p.s0 + p.d) {
    p.moving = false;
    p.end = p.s0 + p.d;
  }
  if (p.moving || !dir || t < p.until.freeze) return null;
  const d = t < p.until.swap ? REVERSE[dir] : dir;
  const [dc, dr] = DIRS[d];
  const nc = p.c + dc, nr = p.r + dr;
  if (!canEnter(map, nc, nr, t)) return 'bump';
  // gleich nach dem letzten Schritt weiterlaufen, ohne Lücke (sonst wird man beim Gedrückthalten langsamer)
  const s0 = p.end != null && t - p.end < 0.05 && p.end >= p.until.freeze ? p.end : t;
  p.fc = p.c; p.fr = p.r; p.c = nc; p.r = nr;
  p.s0 = s0;
  p.d = s0 < p.until.turbo ? TURBO_STEP : STEP;
  p.moving = true;
  p.steps.push({ t: s0, fc: p.fc, fr: p.fr, c: nc, r: nr, d: p.d });
  if (p.steps.length > 400) p.steps.splice(0, 100);
  return 'step';
}

// Position aus einer Liste von Schritten (Zeitlupe, Figur des Gegners): { x, y } oder null
export function posFromSteps(steps, t, fallback = null) {
  let last = null;
  for (const s of steps) { if (s.t <= t) last = s; else break; }
  if (!last) {
    if (steps.length) return { x: steps[0].fc + 0.5, y: steps[0].fr + 0.5 };
    return fallback;
  }
  const f = last.d > 0 ? Math.min(1, Math.max(0, (t - last.t) / last.d)) : 1;
  return { x: last.fc + 0.5 + (last.c - last.fc) * f, y: last.fr + 0.5 + (last.r - last.fr) * f };
}

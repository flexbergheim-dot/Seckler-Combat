// Hüpf-Rennen – Strecke und Physik (ohne Anzeige).
// Beide Handys bauen aus derselben Zufallszahl (seed) genau dieselbe Strecke.
// Jeder hüpft auf seiner eigenen Kopie: Was einer einsammelt oder kaputt macht,
// ist beim anderen noch da.

export const W = 100;               // Breite der Welt; links und rechts sind verbunden
export const VIEW_H = 160;          // sichtbare Höhe – auf jedem Handy gleich viel
export const GRAV = 440;            // Schwerkraft
export const V_JUMP = 200;          // Absprung (≈ 45 hoch)
export const V_X = 90;              // Tempo beim Lenken
export const HEAVY = Math.sqrt(2 / 3); // „Schwer“: nur ⅔ so hoch
export const BOOST = 1.3;           // Booster: höher und schneller
export const SPRING = 1.85;         // Sprungfeder: etwa eine Bildschirmhöhe
export const SECTIONS = 6;          // 5 Fahnen teilen die Strecke in 6 Abschnitte
export const KINDS = ['freeze', 'ink', 'swap', 'heavy', 'shield'];
export const DURATION = { freeze: 2, ink: 3, swap: 4, heavy: 4 };
export const BOOST_JUMPS = 3;       // so viele Sprünge hält ein Booster
export const BOOST_EVERY = 10;      // Sekunden deutlich hinten -> Booster
export const RESPAWN = 0.8;         // kurze Pause nach dem Runterfallen
export const FIG = 11;              // Größe der Figur
const MAX_UP = 24;                  // Hauptweg: höchstens so hoch (mit „Schwer“ sicher erreichbar)
const MAX_SIDE = 35;                // … und höchstens so weit zur Seite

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

export const wrap = (x) => ((x % W) + W) % W;
// kürzester Weg von a nach b (links/rechts verbunden), mit Vorzeichen
export function wdist(a, b) {
  let d = wrap(b - a);
  if (d > W / 2) d -= W;
  return d;
}

// x-Position einer Plattform zur Rennzeit t (bewegliche schwingen hin und her)
export function platX(p, t) {
  return p.a ? wrap(p.x + p.a * Math.sin(p.w2 * t + p.ph)) : p.x;
}

// ---------------------------------------------------------------------
// Strecke bauen
// Plattform: { id, x, y, w, t: 'n' normal | 'b' brüchig | 'm' beweglich | 's' Fahne/Start (ganze Breite),
//              a, w2, ph (Bewegung), spring (Versatz der Feder) , main (gehört zum Hauptweg) }
// Symbol:    { id, x, y, k (Inhalt) }
// ---------------------------------------------------------------------
export function makeTrack(seed, goal) {
  const r = rng(seed);
  const between = (a, b) => a + (b - a) * r();
  const plats = [];
  const items = [];
  const stations = [];
  const add = (p) => { p.id = plats.length; plats.push(p); return p; };
  const sec = goal / SECTIONS;
  for (let k = 1; k < SECTIONS; k++) stations.push(Math.round(sec * k));

  add({ x: 50, y: 0, w: W, t: 's', k: 0 });
  // Hauptweg Abschnitt für Abschnitt: von einer Fahne zur nächsten (zuletzt bis ins Ziel).
  // Er besteht nur aus festen Plattformen – brüchige sind immer nur Abkürzungen,
  // damit man nie hängen bleibt, wenn eine schon kaputt ist.
  const bySection = [];
  let x = between(0, W);
  for (let s = 0; s < SECTIONS; s++) {
    const y0 = s === 0 ? 0 : stations[s - 1];
    const y1 = s === SECTIONS - 1 ? goal : stations[s];
    const list = [];
    let y = y0;
    let prev = null; // auf einer Fahne kann man überall stehen
    for (;;) {
      const rest = y1 - y;
      if (rest <= MAX_UP) break;
      const lvl = y / goal;
      const hi = Math.min(MAX_UP, 16 + 8 * lvl, rest - 10);
      y += between(13, Math.max(13, hi));
      const t = r() > 0.95 - 0.14 * lvl ? 'm' : 'n';
      const a = t === 'm' ? between(5, 10) : 0;
      const side = MAX_SIDE - a - (prev ? prev.a || 0 : 0);
      x = prev ? wrap(x + between(-side, side)) : between(0, W);
      const p = add({
        x, y: Math.round(y * 10) / 10, w: Math.round(between(17, 23) - 5 * lvl), t, main: true,
        a, w2: t === 'm' ? between(1.1, 2.0) : 0, ph: t === 'm' ? between(0, 6.283) : 0,
      });
      if (t === 'n' && r() < 0.05) p.spring = Math.round(between(-p.w / 2 + 3, p.w / 2 - 3));
      list.push(p);
      prev = p;
    }
    bySection.push(list);
    if (s < SECTIONS - 1) add({ x: 50, y: stations[s], w: W, t: 's', k: s + 1 });
  }

  const near = (x0, y0, w0) => plats.some((p) => Math.abs(p.y - y0) < 7 &&
    (p.t === 's' || Math.abs(wdist(p.x, x0)) < (p.w + w0) / 2 + 4 + (p.a || 0)));
  // Brüchige Zwischenstufen zwischen zwei Hauptweg-Plattformen
  for (const list of bySection) {
    for (let i = 1; i < list.length; i++) {
      const p = list[i - 1], n = list[i];
      const lvl = p.y / goal;
      if (n.y - p.y < 17 || r() > 0.12 + 0.2 * lvl) continue;
      const y0 = Math.round(((p.y + n.y) / 2 + between(-2, 2)) * 10) / 10;
      const x0 = wrap(p.x + wdist(p.x, n.x) * between(0.3, 0.7) + between(-8, 8));
      const w0 = Math.round(between(14, 19));
      if (!near(x0, y0, w0)) add({ x: x0, y: y0, w: w0, t: 'b', a: 0, w2: 0, ph: 0 });
    }
  }
  // Extra-Plattformen: Abkürzungen und Fallen, nie zu dicht an anderen
  for (let band = 30; band < goal - 30; band += 26) {
    if (r() > 0.55) continue;
    const lvl = band / goal;
    const y0 = Math.round((band + between(0, 26)) * 10) / 10;
    const w0 = Math.round(between(14, 20) - 3 * lvl);
    const x0 = between(0, W);
    const roll = r();
    const t = roll < 0.22 + 0.12 * lvl ? 'b' : roll > 0.88 ? 'm' : 'n';
    if (y0 >= goal - 10 || near(x0, y0, w0)) continue;
    add({ x: x0, y: y0, w: w0, t, a: t === 'm' ? between(10, 20) : 0, w2: t === 'm' ? between(0.8, 1.6) : 0,
      ph: t === 'm' ? between(0, 6.283) : 0 });
  }

  // Überraschungs-Symbole: eins pro Abschnitt, knapp über einer Hauptweg-Plattform
  bySection.forEach((list, s) => {
    const ok = list.filter((p, i) => i >= 2 && i < list.length - 2 && p.t === 'n');
    const p = ok.length ? ok[Math.floor(r() * ok.length)] : null;
    const k = KINDS[Math.floor(r() * KINDS.length)];
    if (!p) return;
    items.push({ id: items.length, x: wrap(p.x + between(-12, 12)), y: Math.round(p.y + between(12, 20)), k, s });
  });

  const byId = plats.slice();
  plats.sort((p, q) => p.y - q.y || p.id - q.id);
  return { seed, goal, stations, plats, items, byId };
}

// Index der ersten Plattform mit y >= v (Plattformen sind nach Höhe sortiert)
export function firstAtOrAbove(plats, v) {
  let lo = 0, hi = plats.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (plats[mid].y < v) lo = mid + 1; else hi = mid;
  }
  return lo;
}

// ---------------------------------------------------------------------
// Spielfigur
// ---------------------------------------------------------------------
export function newRunner() {
  return {
    x: 50, y: 0, vx: 0, vy: V_JUMP, cam: -VIEW_H * 0.12,
    station: 0,          // letzte erreichte Fahne (0 = Start)
    best: 0,             // höchster Punkt bisher
    broken: new Set(),   // zerbrochene Plattformen (nur bei mir)
    got: new Set(),      // eingesammelte Symbole
    boost: 0,            // restliche Booster-Sprünge
    shield: false,
    until: { freeze: 0, ink: 0, swap: 0, heavy: 0, respawn: 0 },
    falls: 0,
    done: false,
  };
}

// Absprung-Tempo für den nächsten Sprung (ohne Booster-Verbrauch)
export function jumpSpeed(rn, t, spring) {
  let v = V_JUMP * (spring ? SPRING : 1);
  if (t < rn.until.heavy) v *= HEAVY;
  if (rn.boost > 0) v *= BOOST;
  return v;
}

const springHit = (p, x, t) => p.spring != null && Math.abs(wdist(wrap(platX(p, t) + p.spring), x)) <= 4.5;

// Eine Plattform, auf der man in diesem Schritt landet (von oben kommend)
function landing(tr, rn, fromY, t) {
  const plats = tr.plats;
  let i = firstAtOrAbove(plats, rn.y) ;
  let best = null;
  for (; i < plats.length && plats[i].y <= fromY; i++) {
    const p = plats[i];
    if (rn.broken.has(p.id)) continue;
    if (p.t !== 's' && Math.abs(wdist(platX(p, t), rn.x)) > p.w / 2 + 3) continue;
    if (!best || p.y > best.y) best = p;
  }
  return best;
}

// Ein Rechenschritt. dir: -1 links, 0, 1 rechts. Gibt Ereignisse zurück.
export function step(rn, tr, dt, t, dir) {
  const ev = [];
  if (rn.done) return ev;
  if (t < rn.until.respawn || t < rn.until.freeze) return ev; // hängt fest
  if (t < rn.until.swap) dir = -dir;

  rn.vx += (dir * V_X - rn.vx) * Math.min(1, dt * 14);
  rn.x = wrap(rn.x + rn.vx * dt);

  const fromY = rn.y;
  rn.vy -= GRAV * dt;
  rn.y += rn.vy * dt;
  if (rn.vy < 0) {
    const p = landing(tr, rn, fromY, t);
    if (p) {
      const spring = springHit(p, rn.x, t);
      rn.y = p.y;
      rn.vy = jumpSpeed(rn, t, spring);
      if (rn.boost > 0) rn.boost -= 1;
      rn.jumps = (rn.jumps || 0) + 1;
      rn.lastY = p.y;
      rn.same = rn.last === p.id ? (rn.same || 0) + 1 : 0;
      rn.last = p.id;
      if (p.t === 'b') { rn.broken.add(p.id); ev.push({ e: 'break', p }); }
      ev.push({ e: spring ? 'spring' : 'bounce', p });
    }
  }

  if (rn.y > rn.best) rn.best = rn.y;
  while (rn.station < tr.stations.length && rn.y >= tr.stations[rn.station]) {
    rn.station += 1;
    ev.push({ e: 'station', k: rn.station });
  }

  for (const it of tr.items) {
    if (rn.got.has(it.id)) continue;
    if (Math.abs(wdist(rn.x, it.x)) < 8 && Math.abs(rn.y + FIG / 2 - it.y) < 8) {
      rn.got.add(it.id);
      if (it.k === 'shield') rn.shield = true;
      ev.push({ e: 'item', it });
    }
  }

  if (rn.y >= tr.goal) {
    rn.done = true;
    ev.push({ e: 'finish' });
    return ev;
  }

  rn.cam = Math.max(rn.cam, rn.y - VIEW_H * 0.45);
  if (rn.y < rn.cam - 14) {
    // runtergefallen: an der letzten Fahne weiter
    const sy = rn.station ? tr.stations[rn.station - 1] : 0;
    rn.y = sy; rn.vy = 0; rn.vx = 0;
    rn.cam = sy - VIEW_H * 0.2;
    rn.until.respawn = t + RESPAWN;
    rn.falls += 1;
    ev.push({ e: 'fall', k: rn.station });
  }
  return ev;
}

// Störaktion trifft mich: Schild fängt sie ab
export function hit(rn, kind, t) {
  if (!DURATION[kind]) return 'none';
  if (rn.shield) { rn.shield = false; return 'blocked'; }
  rn.until[kind] = t + DURATION[kind]; // läuft schon eine, fängt ihre Zeit nur neu an
  return 'hit';
}

// ---------------------------------------------------------------------
// Computer-Steuerung (nur zum Testen): sucht sich nach jedem Absprung die
// höchste Plattform, die er sicher erreicht, und lenkt dorthin.
// ---------------------------------------------------------------------
// Wie weit kommt man seitlich in tl Sekunden, wenn man jetzt mit vx in Richtung dir fliegt?
function sideReach(vxDir, tl) {
  return V_X * tl - (V_X - vxDir) * (1 - Math.exp(-14 * tl)) / 14;
}
export function landTime(rn, py) {
  const disc = rn.vy * rn.vy - 2 * GRAV * (py - rn.y);
  return disc < 0 ? -1 : (rn.vy + Math.sqrt(disc)) / GRAV;
}
function aimX(p, t) {
  const px = platX(p, t);
  return p.spring != null ? wrap(px + p.spring) : px;
}
export function reachable(rn, p, t, safety) {
  if (rn.broken.has(p.id)) return false;
  const tl = landTime(rn, p.y);
  if (tl <= 0.02) return false;
  if (p.t === 's') return true;
  const d = wdist(rn.x, aimX(p, t + tl));
  const need = Math.max(0, Math.abs(d) - (p.spring != null ? 3 : p.w / 2 - 2));
  if (need === 0) return true;
  return need <= sideReach(Math.sign(d) * rn.vx, tl) * safety;
}

export function autopilot(rn, tr, t) {
  if (rn.done || t < rn.until.respawn || t < rn.until.freeze) return 0;
  if (rn.tgFor !== rn.jumps) { rn.tg = null; rn.tgFor = rn.jumps; } // nach jedem Absprung neu wählen
  let tg = rn.tg != null ? tr.byId[rn.tg] : null;
  if (!tg || !reachable(rn, tg, t, 1)) {
    const apex = rn.vy > 0 ? rn.y + (rn.vy * rn.vy) / (2 * GRAV) : rn.y;
    const pick = (lo) => {
      let best = -Infinity, found = null;
      const plats = tr.plats;
      for (let i = firstAtOrAbove(plats, lo); i < plats.length && plats[i].y < apex - 1.5; i++) {
        const p = plats[i];
        if (p.id === rn.last && rn.same >= 2 && p.t !== 's') continue; // nicht ewig auf derselben Stelle hüpfen
        if (!reachable(rn, p, t, 0.85)) continue;
        const score = p.y + (p.spring != null ? 25 : 0) - (p.t === 'b' ? 4 : 0);
        if (score > best) { best = score; found = p; }
      }
      return found;
    };
    // erst nur Plattformen ab der Höhe, von der ich abgesprungen bin (tiefere fängt meist die eigene ab)
    tg = (rn.lastY != null ? pick(rn.lastY - 0.5) : null) || pick(rn.y - 70);
    rn.tg = tg ? tg.id : null;
  }
  if (!tg) return 0;
  const tl = Math.max(0, landTime(rn, tg.y));
  let d = tg.t === 's' ? 0 : wdist(rn.x, aimX(tg, t + tl));
  if (tg.t === 's') {
    // auf einer Fahne: schon mal unter die nächste Plattform darüber laufen
    let bestD = Infinity;
    const plats = tr.plats;
    for (let i = firstAtOrAbove(plats, tg.y + 2); i < plats.length && plats[i].y < tg.y + 40; i++) {
      const p = plats[i];
      if (rn.broken.has(p.id) || p.t === 's') continue;
      const dd = wdist(rn.x, platX(p, t));
      if (Math.abs(dd) < Math.abs(bestD)) bestD = dd;
    }
    if (bestD !== Infinity) d = bestD;
  }
  let dir = Math.abs(d) < 1.5 ? 0 : Math.sign(d);
  if (t < rn.until.swap) dir = -dir;
  return dir;
}

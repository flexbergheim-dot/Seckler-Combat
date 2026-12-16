// Schiffe versenken – Spielansicht (Rahmen, Timer usw. kommen aus match.js)
// 8×8 Felder (0..63, Zeile = Feld / 8), Flotte 4-3-3-2-2, 1 Feld Abstand, Treffer = nochmal.
import { h, toast, nameTag, ts, beerIcon } from './ui.js';
import { foundEgg } from './eggs.js';

export const N = 8;
export const FLEET = [4, 3, 3, 2, 2];
export const TOTAL = FLEET.reduce((a, b) => a + b, 0);
const CORNERS = [0, N - 1, N * (N - 1), N * N - 1];
const SETUP_SECONDS = 60;
const AUTO_SUBMIT_AT = 3; // Sekunden vor Ablauf wird automatisch fertig gesetzt

const rc = (i) => [Math.floor(i / N), i % N];

// Felder eines Schiffs ab (r, c); ragt es über den Rand, wird es hineingeschoben
export function shipCells(r, c, len, horiz) {
  if (horiz) c = Math.min(c, N - len); else r = Math.min(r, N - len);
  return Array.from({ length: len }, (_, k) => (horiz ? r * N + c + k : (r + k) * N + c));
}

// das Feld selbst und seine bis zu 8 Nachbarn
export function around(i) {
  const [r, c] = rc(i);
  const out = [];
  for (let dr = -1; dr <= 1; dr++) for (let dc = -1; dc <= 1; dc++) {
    const nr = r + dr, nc = c + dc;
    if (nr >= 0 && nr < N && nc >= 0 && nc < N) out.push(nr * N + nc);
  }
  return out;
}

// Passt ein Schiff (cells) zu den übrigen Schiffen? (keine Überlappung, kein Berühren)
export function fits(ships, skip, cells) {
  const blocked = new Set();
  ships.forEach((s, k) => { if (k !== skip && s) s.forEach((x) => around(x).forEach((y) => blocked.add(y))); });
  return cells.every((x) => !blocked.has(x));
}

const isHoriz = (cells) => cells.length < 2 || cells[1] - cells[0] === 1;

// Zufällige Flotte; vorhandene Schiffe (keep) bleiben nach Möglichkeit stehen
export function randomFleet(keep) {
  const tryOnce = (base) => {
    const ships = FLEET.map((_, k) => (base && base[k]) || null);
    for (let k = 0; k < FLEET.length; k++) {
      if (ships[k]) continue;
      let placed = false;
      for (let t = 0; t < 100 && !placed; t++) {
        const horiz = Math.random() < 0.5;
        const r = Math.floor(Math.random() * (horiz ? N : N - FLEET[k] + 1));
        const c = Math.floor(Math.random() * (horiz ? N - FLEET[k] + 1 : N));
        const cells = shipCells(r, c, FLEET[k], horiz);
        if (fits(ships, k, cells)) { ships[k] = cells; placed = true; }
      }
      if (!placed) return null;
    }
    return ships;
  };
  if (keep && keep.some(Boolean)) {
    for (let a = 0; a < 100; a++) { const f = tryOnce(keep); if (f) return f; }
  }
  for (let a = 0; a < 300; a++) { const f = tryOnce(null); if (f) return f; }
  return null;
}

// Das Flaggschiff (das längste Schiff) trägt eine kleine Sansibar-Flagge – auf seinem 2. Feld
const FLAG_LEN = Math.max(...FLEET);
function flagCell(ships) {
  const ship = (ships || []).find((x) => Array.isArray(x) && x.length === FLAG_LEN);
  return ship ? ship.slice().sort((a, b) => a - b)[1] : -1;
}

export function createView(ctx) {
  const root = h('div', { class: 'bs' });
  ctx.area.append(root);

  let mode = null; // 'setup' | 'battle'
  const layout = FLEET.map((len) => ({ len, cells: null, horiz: true }));
  let selected = 0;
  let submitting = false;
  let pendingFleet = null; // gerade abgeschickt (wird sofort angezeigt)
  let myFleet = null;      // vom Server bestätigt
  let fleetLoading = false;
  let sending = false;
  let lastAutoTry = 0;

  // DOM-Referenzen
  let setupGrid, setupCells = [], dockBtns = [], readyBtn;
  let oppGrid, oppCells = [], myCells = [], waitEl, infoEl, bottleHint, bottleEls = null;

  const meN = () => (ctx.match.p1 === ctx.me.id ? 1 : 2);
  const oppN = () => 3 - meN();

  function setColors() {
    root.style.setProperty('--mine', ctx.me.color || '#fff');
    root.style.setProperty('--opp', ctx.opponent ? ctx.opponent.color : '#888');
  }

  function bad(msg, el) {
    toast(msg);
    if (el) { el.classList.remove('shake'); void el.offsetWidth; el.classList.add('shake'); }
  }

  // ---------------------------------------------------------------- Setzen
  function buildSetup() {
    mode = 'setup';
    root.innerHTML = '';
    setupGrid = h('div', { class: 'bs-grid' });
    setupCells = [];
    for (let i = 0; i < N * N; i++) {
      const b = h('button', { class: 'bs-cell', 'aria-label': `Feld ${i + 1}`, onclick: () => tapSetup(i) });
      setupCells.push(b);
      setupGrid.append(b);
    }
    dockBtns = FLEET.map((len, k) => h('button', {
      class: 'bs-ship', 'aria-label': `${len}er-Schiff`,
      onclick: () => { selected = k; updateSetup(); },
    }, Array.from({ length: len }, (_, j) => h('i', { class: len === FLAG_LEN && j === 1 ? 'flag' : null }))));
    readyBtn = h('button', { class: 'btn', onclick: () => submit(false) }, 'Fertig');
    root.append(
      h('p', { class: 'hint center bs-help' }, 'Schiff unten antippen, dann aufs Feld tippen. Nochmal aufs Schiff tippen = drehen.'),
      setupGrid,
      h('div', { class: 'bs-dock' }, dockBtns),
      h('div', { class: 'btn-row' },
        h('button', { class: 'btn ghost small', onclick: rotate }, '↻ Drehen'),
        h('button', { class: 'btn ghost small', onclick: randomize }, '🎲 Zufällig')),
      readyBtn);
    updateSetup();
  }

  function updateSetup() {
    const owner = new Map();
    layout.forEach((s, k) => s.cells && s.cells.forEach((x) => owner.set(x, k)));
    const fc = flagCell(layout.map((s) => s.cells));
    setupCells.forEach((b, i) => {
      const k = owner.has(i) ? owner.get(i) : -1;
      const cls = 'bs-cell' + (k >= 0 ? ' ship' : '') + (k >= 0 && k === selected ? ' sel' : '') + (i === fc ? ' flag' : '');
      if (b.className !== cls) b.className = cls;
    });
    dockBtns.forEach((b, k) => {
      b.className = 'bs-ship' + (layout[k].cells ? ' placed' : '') + (k === selected ? ' sel' : '') + (layout[k].horiz ? '' : ' vert');
    });
    const missing = layout.filter((s) => !s.cells).length;
    readyBtn.disabled = missing > 0 || submitting;
    readyBtn.textContent = submitting ? 'Sende…' : missing ? `Noch ${missing} ${missing === 1 ? 'Schiff' : 'Schiffe'} setzen` : 'Fertig ✓';
  }

  function tapSetup(i) {
    if (submitting) return;
    const k = layout.findIndex((s) => s.cells && s.cells.includes(i));
    if (k >= 0 && k !== selected) { selected = k; updateSetup(); return; }
    if (k >= 0 && k === selected) { rotate(); return; }
    if (selected < 0) selected = layout.findIndex((s) => !s.cells);
    if (selected < 0) { toast('Alle Schiffe stehen. Tippe ein Schiff an, um es zu verschieben.'); return; }
    const s = layout[selected];
    const [r, c] = rc(i);
    const cells = shipCells(r, c, s.len, s.horiz);
    if (!fits(layout.map((x) => x.cells), selected, cells)) { bad('Schiffe brauchen 1 Feld Abstand.', setupGrid); return; }
    s.cells = cells;
    selected = layout.findIndex((x) => !x.cells);
    updateSetup();
  }

  function rotate() {
    if (submitting) return;
    if (selected < 0) { toast('Tippe zuerst ein Schiff an.'); return; }
    const s = layout[selected];
    if (!s.cells) { s.horiz = !s.horiz; updateSetup(); return; }
    const [r, c] = rc(s.cells[0]);
    const cells = shipCells(r, c, s.len, !s.horiz);
    if (!fits(layout.map((x) => x.cells), selected, cells)) { bad('Drehen geht hier nicht – zu nah an einem anderen Schiff.', setupGrid); return; }
    s.cells = cells;
    s.horiz = !s.horiz;
    updateSetup();
  }

  function randomize() {
    if (submitting) return;
    const f = randomFleet();
    if (!f) return;
    layout.forEach((s, k) => { s.cells = f[k]; s.horiz = isHoriz(f[k]); });
    selected = -1;
    updateSetup();
  }

  async function submit(auto) {
    if (submitting || mode !== 'setup') return;
    if (layout.some((s) => !s.cells)) {
      if (!auto) return;
      const f = randomFleet(layout.map((s) => s.cells));
      if (!f) return;
      layout.forEach((s, k) => { s.cells = f[k]; s.horiz = isHoriz(f[k]); });
    }
    submitting = true;
    updateSetup();
    pendingFleet = layout.map((s) => s.cells.slice().sort((a, b) => a - b));
    const res = await ctx.call('bs_place', { p_ships: pendingFleet });
    submitting = false;
    if (!res) { pendingFleet = null; if (mode === 'setup') updateSetup(); }
  }

  // ---------------------------------------------------------------- Schlacht
  function buildBattle() {
    mode = 'battle';
    root.innerHTML = '';
    oppGrid = h('div', { class: 'bs-grid' });
    oppCells = [];
    for (let i = 0; i < N * N; i++) {
      const b = h('button', { class: 'bs-cell', 'aria-label': `Feld ${i + 1}`, onclick: () => shoot(i) });
      oppCells.push(b);
      oppGrid.append(b);
    }
    const myGrid = h('div', { class: 'bs-grid small' });
    myCells = [];
    for (let i = 0; i < N * N; i++) {
      const d = h('div', { class: 'bs-cell' });
      myCells.push(d);
      myGrid.append(d);
    }
    waitEl = h('div', { class: 'bs-wait', hidden: true });
    infoEl = h('div', { class: 'bs-info' });
    bottleEls = null;
    // Bierflasche (in etwa jedem 2. Spiel): versteckt, auf beiden Meeren im selben Feld
    bottleHint = h('p', { class: 'bottle-hint', hidden: true },
      beerIcon(), ' Eine Bierflasche liegt versteckt auf freiem Wasser: Wer ihr Feld zuerst beschießt, bekommt +1 Bier.');
    root.append(
      h('div', { class: 'bs-label' }, 'Gegnerisches Meer'),
      h('div', { class: 'bs-target' }, oppGrid, waitEl),
      bottleHint,
      h('div', { class: 'bs-bottom' },
        h('div', { class: 'bs-mine' }, h('div', { class: 'bs-label' }, 'Deine Flotte'), myGrid),
        infoEl));
  }

  const listOf = (s, key) => (Array.isArray(s[key]) ? s[key] : []);
  function waterAround(ships) {
    const w = new Set();
    ships.forEach((ship) => ship.forEach((x) => around(x).forEach((y) => w.add(y))));
    return w;
  }

  function canShoot(m) {
    return m && m.status === 'active' && m.state.phase === 'battle' && m.turn === ctx.me.id && !sending;
  }

  function updateBattle(m, prev) {
    const s = m.state, me = meN(), op = oppN();
    const last = s.last;
    const ps = prev && prev.state ? prev.state : null;

    // Gegnerisches Meer: meine Schüsse
    const hits = new Set(listOf(s, 'hits' + me)), miss = new Set(listOf(s, 'miss' + me));
    if (CORNERS.every((c) => hits.has(c) || miss.has(c))) foundEgg('corners');   // Geheimnis, siehe eggs.js
    const sunkShips = listOf(s, 'sunk' + me);
    const sunk = new Set(sunkShips.flat());
    const water = waterAround(sunkShips);
    const revealShips = m.status !== 'active' && s.fleets && Array.isArray(s.fleets[op]) ? s.fleets[op] : [];
    const reveal = new Set(revealShips.flat());
    const seenBefore = ps ? new Set([...listOf(ps, 'hits' + me), ...listOf(ps, 'miss' + me)]) : null;
    const oppFlag = flagCell([...sunkShips, ...revealShips]);   // erst zu sehen, wenn es versenkt ist (oder am Ende)
    // Bierflasche: das Feld kennt die App erst, wenn sie geschnappt ist (oder am Ende)
    const bt = s.bottle && typeof s.bottle === 'object' ? s.bottle : null;
    const bCell = bt && Number.isInteger(bt.cell) ? bt.cell : -1;
    if (bCell >= 0 && !bottleEls) {
      bottleEls = [oppCells[bCell], myCells[bCell]].filter(Boolean).map((c) => {
        const e = beerIcon('beer bs-beer', 'Bierflasche');
        c.append(e);
        return e;
      });
    }
    // keiner hat sie gefunden: am Ende deutlich zeigen (blinkt kurz), das Ergebnis kommt etwas später
    if (bottleEls) bottleEls.forEach((e) => e.classList.toggle('missed', bt.by == null));
    bottleHint.hidden = !bt || bCell >= 0 || m.status !== 'active' || s.phase !== 'battle';
    oppCells.forEach((b, i) => {
      let cls = 'bs-cell';
      if (sunk.has(i)) cls += ' sunk';
      else if (hits.has(i)) cls += ' hit';
      else if (miss.has(i)) cls += ' miss';
      else if (water.has(i)) cls += ' water';
      else cls += reveal.has(i) ? ' unknown reveal' : ' unknown';
      if (i === oppFlag) cls += ' flag';
      if (last && last.by === me && last.c === i) cls += ' last';
      if (seenBefore && (hits.has(i) || miss.has(i)) && !seenBefore.has(i)) cls += ' fresh';
      if (i === bCell) cls += bt.by == null ? ' beer-cell beer-missed' : ' beer-cell';
      if (b.className !== cls) b.className = cls;
    });
    oppGrid.classList.toggle('can-shoot', canShoot(m));

    // Meine Flotte: Schüsse des Gegners
    const fleet = myFleet || (s.fleets && Array.isArray(s.fleets[me]) ? s.fleets[me] : null) || pendingFleet || [];
    const mine = new Set(fleet.flat());
    const oHits = new Set(listOf(s, 'hits' + op)), oMiss = new Set(listOf(s, 'miss' + op));
    const oSunkShips = listOf(s, 'sunk' + op);
    const oSunk = new Set(oSunkShips.flat());
    const oWater = waterAround(oSunkShips);
    const myFlag = flagCell(fleet);
    myCells.forEach((d, i) => {
      let cls = 'bs-cell';
      if (mine.has(i)) cls += ' ship';
      if (i === myFlag) cls += ' flag';
      if (oSunk.has(i)) cls += ' sunk';
      else if (oHits.has(i)) cls += ' hit';
      else if (oMiss.has(i)) cls += ' miss';
      else if (oWater.has(i) && !mine.has(i)) cls += ' water';
      if (last && last.by === op && last.c === i) cls += ' last';
      if (i === bCell) cls += bt.by == null ? ' beer-cell beer-missed' : ' beer-cell';
      if (d.className !== cls) d.className = cls;
    });
    if (ps && listOf(s, 'hits' + op).length > listOf(ps, 'hits' + op).length && navigator.vibrate) navigator.vibrate(80);

    // Warten, bis der Gegner seine Schiffe gesetzt hat
    if (m.status === 'active' && s.phase === 'setup') {
      waitEl.hidden = false;
      waitEl.innerHTML = '';
      waitEl.append(h('span', {}, 'Warte, bis ', nameTag(ctx.opponent), ' die Schiffe gesetzt hat…'));
    } else waitEl.hidden = true;

    // Übersicht: welche Schiffe sind noch übrig?
    const fleetRow = (label, sunkList) => {
      const left = sunkList.map((x) => x.length);
      return h('div', { class: 'bs-fleetrow' },
        h('span', { class: 'bs-label' }, label),
        h('div', { class: 'bs-ships' }, FLEET.map((len) => {
          const j = left.indexOf(len);
          if (j >= 0) left.splice(j, 1);
          return h('span', { class: 'bs-ship mini' + (j >= 0 ? ' gone' : '') }, Array.from({ length: len }, () => h('i')));
        })));
    };
    infoEl.innerHTML = '';
    infoEl.append(
      fleetRow('Gegner', sunkShips),
      fleetRow('Du', oSunkShips),
      h('div', { class: 'bs-score' }, `Treffer ${hits.size}/${TOTAL}`));

    // Eigene Flotte nachladen (z. B. nach Neuladen oder wenn die App automatisch gesetzt hat)
    if (!myFleet && s['ready' + me] && !fleetLoading && m.status === 'active') {
      fleetLoading = true;
      ctx.rpc('bs_my_fleet')
        .then((f) => { if (Array.isArray(f)) { myFleet = f; ctx.rerender(); } })
        .catch(() => {})
        .finally(() => { fleetLoading = false; });
    }
  }

  async function shoot(i) {
    const m = ctx.match;
    if (!canShoot(m)) return;
    const b = oppCells[i];
    if (!b.classList.contains('unknown')) return;
    sending = true;
    b.classList.add('pending');
    oppGrid.classList.remove('can-shoot');
    await ctx.call('bs_shoot', { p_cell: i });
    sending = false;
    b.classList.remove('pending');
    if (mode === 'battle') oppGrid.classList.toggle('can-shoot', canShoot(ctx.match));
  }

  // Spiel vorbei, und die Bierflasche hat keiner gefunden (ihr Feld ist jetzt bekannt)
  const bottleMissed = (m) => {
    const bt = m.state && m.state.bottle;
    return m.status === 'finished' && !!bt && typeof bt === 'object' && Number.isInteger(bt.cell) && bt.by == null;
  };

  return {
    reviewable: true,
    isStale: (old, row) => (Number(row.state.seq) || 0) < (Number(old.state.seq) || 0),
    timerTotal: (m) => (m.state.phase === 'setup' ? SETUP_SECONDS : 20),
    // nicht gefundene Flasche: erst ca. 2 Sekunden auf dem Spielfeld zeigen, dann das Ergebnis
    resultDelay: (m) => (bottleMissed(m) ? 2200 : 1200),
    resultInfo: (m) => (bottleMissed(m) ? h('span', {}, beerIcon(), ' Die Bierflasche hat keiner gefunden.') : null),

    status(m) {
      const s = m.state, me = meN(), op = oppN();
      const opp = ctx.opponent;
      if (s.phase === 'setup') {
        if (!s['ready' + me]) {
          return h('span', {}, h('b', {}, 'Setze deine Schiffe!'),
            s['ready' + op] ? h('span', { class: 'muted' }, ` (${opp ? opp.name : 'Gegner'} ist schon fertig)`) : null);
        }
        return h('span', {}, 'Warte auf ', nameTag(opp), '…');
      }
      const last = s.last;
      if (m.turn === ctx.me.id) {
        if (last && last.by === me && last.hit) return h('b', {}, last.sunk ? 'Versenkt! Du darfst nochmal.' : 'Treffer! Du darfst nochmal.');
        return h('b', {}, 'Du bist dran – schieß!');
      }
      if (last && last.by === op && last.hit) {
        return h('span', {}, nameTag(opp), last.sunk ? ' hat ein Schiff versenkt und darf nochmal…' : ' hat getroffen und darf nochmal…');
      }
      return h('span', {}, nameTag(opp), ' zielt…');
    },

    render(m, prev) {
      setColors();
      const s = m.state, me = meN();
      const inSetup = m.status === 'active' && s.phase === 'setup' && !s['ready' + me];
      if (inSetup) {
        if (mode !== 'setup') buildSetup(); else updateSetup();
        return;
      }
      if (mode !== 'battle') buildBattle();
      updateBattle(m, prev);
    },

    tick(m) {
      if (mode !== 'setup' || submitting || m.status !== 'active' || m.state.phase !== 'setup') return;
      const left = (ts(m.turn_deadline) - ctx.serverNow()) / 1000;
      if (left <= AUTO_SUBMIT_AT && Date.now() - lastAutoTry > 3000) {
        lastAutoTry = Date.now();
        submit(true);
      }
    },
  };
}

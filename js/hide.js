// Nicklas sucht – Spielansicht (Rahmen, Ergebnis, Aufgeben usw. kommen aus match.js)
// Ablauf: warten, bis beide die Karte geladen haben → Countdown 3-2-1 → bis einer entdeckt wird
// (höchstens 3 Minuten) → Enthüllung in Zeitlupe → Ergebnis.
// Karte, Nicklas' Runde und Sichtkegel stecken in hide-engine.js. Die Figur des Gegners kommt live über
// einen Funk-Kanal; Truhen, Bierflasche, Störaktionen und „entdeckt“ laufen zusätzlich über den Server.
import { sb } from './core.js';
import { h, ts } from './ui.js';
import { customEmojiImage, beerImage, BEER_RATIO } from './brand.js';
import * as E from './hide-engine.js';

const SIM = 1 / 60;                   // Rechenschritt (s): so oft wird geprüft, ob Nicklas einen sieht
const BEAT = 1;                       // so oft meldet sich meine Figur beim Gegner, auch im Stehen (s)
const SLOW = 0.6;                     // Zeitlupe: so schnell laufen die letzten Sekunden noch mal ab
const REPLAY = 3;                     // … so viele Sekunden
const HOLD = 1.3;                     // so lange bleibt das rote Aufblitzen stehen (s)
const EMOJI_FONT = '"Apple Color Emoji", "Segoe UI Emoji", "Noto Color Emoji", sans-serif';
const TEXT_FONT = '-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif';
// Strand bei Nacht
const SAND = '#1b2232';
const SAND2 = '#1e2537';
const PLANK = '#3a3028';
const PLANK_LINE = '#28211b';
const LIGHT_INK = '#f4f1e8';          // eigene Bild-Emojis hell auf dunklem Grund
const PAPER = '#fbfaf6';
const GOLD = '#f2c94c';
// Nur zum Testen auf dem eigenen Rechner: Test-Zugang und Autopilot (nie auf der echten Seite)
const AUTO = /^(localhost|127\.0\.0\.1)$/.test(location.hostname) && localStorage.getItem('sc_autopilot') === '1';
const ARROWS = { up: '▲', left: '◀', right: '▶', down: '▼' };

// Inhalt der Truhen: mine = Meldung für den, der sie öffnet; sent/got = Störaktion an den Gegner bzw. von ihm;
// practice = Meldung beim Üben (da gibt es keinen Gegner)
const KIND = {
  turbo: { icon: '👟', mine: '👟 Turbo! 3 Sekunden schneller.', practice: '👟 Turbo! 3 Sekunden schneller.' },
  cloak: { icon: '👻', mine: '👻 Tarnkappe! 4 Sekunden unsichtbar für Nicklas.',
    practice: '👻 Tarnkappe! 4 Sekunden unsichtbar für Nicklas.' },
  freeze: { icon: '🧊', sent: (o) => `🧊 ${o} ist 2 Sekunden eingefroren!`, got: (o) => `🧊 ${o} hat dich eingefroren!`,
    practice: '🧊 Einfrieren – im Spiel hängt dein Gegner jetzt 2 s fest' },
  swap: { icon: '🔀', sent: (o) => `🔀 Bei ${o} sind die Pfeile 4 Sekunden vertauscht!`, got: (o) => `🔀 ${o} hat deine Pfeile vertauscht!`,
    practice: '🔀 Pfeile vertauscht – im Spiel läuft dein Gegner jetzt 4 s verkehrt herum' },
  fog: { icon: '🌫️', sent: (o) => `🌫️ Nebel für ${o}!`, got: (o) => `🌫️ ${o} hat dir Nebel geschickt!`,
    practice: '🌫️ Nebel – im Spiel sieht dein Gegner jetzt 3 s fast nichts' },
  spot: { icon: '🔦', mine: '🔦 Rampenlicht! 3 s lang schützt ein Drittel der Hindernisse keinen – auch dich nicht.',
    got: (o) => `🔦 Rampenlicht von ${o}! 3 s lang schützt ein Drittel der Hindernisse keinen.`,
    practice: '🔦 Rampenlicht! 3 s lang schützt ein Drittel der Hindernisse nicht.' },
};

// Tempo von Nicklas als Text: „1,4×“
const tempoText = (t) => `${E.tempoAt(t).toFixed(1).replace('.', ',')}×`;
// 83 s -> „1:23“
function clock(t) {
  const s = Math.max(0, Math.floor(t));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}
// So lange war man versteckt: 41 260 ms -> „41,3 s“, 83 456 ms -> „1:23,5 min“
export function hiddenText(ms) {
  const d = Math.round(ms / 100);
  const s = Math.floor(d / 10);
  return s < 60 ? `${s},${d % 10} s` : `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')},${d % 10} min`;
}
const num = (v) => (v == null || v === '' || Number.isNaN(Number(v)) ? null : Number(v));

export function createView(ctx) {
  const canvas = h('canvas', { class: 'hd-canvas', 'aria-label': 'Nicklas sucht' });
  const keyEls = {};
  for (const d of ['up', 'left', 'right', 'down']) keyEls[d] = h('span', { class: `hd-key ${d}` }, ARROWS[d]);
  const pad = h('div', { class: 'hd-pad', role: 'group', 'aria-label': 'Steuerkreuz' },
    keyEls.up, keyEls.left, h('span', { class: 'hd-mid' }), keyEls.right, keyEls.down);
  const root = h('div', { class: 'hd' }, canvas, pad);
  ctx.area.append(root);
  // Solange das Spiel offen ist, darf die Seite nicht verrutschen (kein Wischen, kein Mitziehen)
  document.documentElement.classList.add('hd-lock');
  window.scrollTo(0, 0);
  const g = canvas.getContext('2d');
  const statusEl = h('span', {}, 'Gleich geht’s los …');

  let map = null;           // Karte (aus dem seed)
  let seed = null;
  let me = null;            // meine Figur
  let gameT0 = null;        // performance.now() bei Spielzeit 0
  let simT = null;          // so weit ist meine Figur gerechnet (Spielzeit, s)
  let raf = null;
  let ended = false;
  let destroyed = false;
  let readySent = false;
  let foundAt = null;       // so lange war ich versteckt (s) – null = noch nicht entdeckt
  let foundSent = false;
  let foundBusy = false;
  let foundLast = 0;
  let oppFoundMs = null;    // so lange war der Gegner versteckt (ms)
  let timeUp = false;
  let lastPoll = 0;
  let lastBeat = -1;
  let god = false;          // nur Tests: Nicklas sieht mich nie
  let autoOn = AUTO && localStorage.getItem('sc_hide_auto') === '1';
  let size = { w: 0, h: 0, k: 1, dpr: 1, pad: 0 };
  let bg = null;            // fertig gezeichneter Strand (ändert sich nur mit der Größe)
  let fogCv = null;
  let replay = null;        // Zeitlupe am Ende { t0, t1, at, losers }
  const msgs = [];          // { text, until, lines }
  const log = [];           // alle Meldungen (nur für Tests)
  const taken = new Map();  // Truhe -> Zeitpunkt (s), zu dem sie geöffnet wurde (laut Server)
  const claimed = new Map(); // Truhen, die ich gerade öffne bzw. die der Gegner live gemeldet hat -> Zeitpunkt
  const opened = [];        // aufspringende Truhen { ch, t }
  const spots = [];         // Rampenlicht { id, at, by, ids }
  const seenHits = new Set();
  const opp = { steps: [], lastMsg: -1e9, cloak: -1, freeze: -1 };
  let bottleTaken = false;
  let bottleTried = false;  // schon zur Flasche gemeldet (der Server entscheidet, wer zuerst da war)
  const flags = { go: false, blink: false, faster: false, bottle: false };   // Hinweise, die schon kamen

  const meN = () => (ctx.match.p1 === ctx.me.id ? 1 : 2);
  // so weit ist das Spiel auf diesem Handy (auch direkt nach dem Neuladen, bevor gerechnet wurde)
  const nowT = () => simT ?? Math.max(0, gameTime() ?? 0);
  const oppN = () => 3 - meN();
  const oppName = () => (ctx.opponent && ctx.opponent.name) || 'Gegner';
  const st = () => (ctx.match && ctx.match.state) || {};

  // Meldung oben im Bild
  function say(text, sec = 2.4) {
    msgs.push({ text, until: performance.now() + sec * 1000, lines: null });
    while (msgs.length > 3) msgs.shift();
    if (AUTO) log.push(text);
  }
  const buzz = (ms) => { if (navigator.vibrate) navigator.vibrate(ms); };

  // ---------- Funk-Kanal zum Gegner ----------
  let chan = null;
  let chanOk = false;
  function openChannel(matchId) {
    chan = sb.channel('hide-' + matchId, { config: { broadcast: { self: false } } });
    chan.on('broadcast', { event: 'pos' }, ({ payload }) => onPos(payload))
      .on('broadcast', { event: 'found' }, ({ payload }) => {
        if (payload && payload.n === oppN() && num(payload.ms) != null) onOppFound(num(payload.ms));
      })
      .on('broadcast', { event: 'chest' }, ({ payload }) => {
        if (payload && payload.n === oppN() && num(payload.id) != null && !claimed.has(num(payload.id))) {
          claimed.set(num(payload.id), Math.max(0, simT ?? 0));
        }
      })
      .on('broadcast', { event: 'hit' }, ({ payload }) => { if (payload) onHit(payload); })
      .subscribe((status) => { chanOk = status === 'SUBSCRIBED'; if (chanOk) lastBeat = -1; });
  }
  function closeChannel() {
    if (chan) sb.removeChannel(chan);
    chan = null;
    chanOk = false;
  }
  function send(event, payload) {
    if (!chan || !chanOk) return;
    chan.send({ type: 'broadcast', event, payload }).catch(() => {});
  }

  // Schritt (oder Standort) des Gegners: s = [t ms, von c, von r, nach c, nach r, Dauer ms]
  function onPos(p) {
    if (!p || p.n !== oppN() || !Array.isArray(p.s) || p.s.length !== 6 || !p.s.every((v) => typeof v === 'number')) return;
    const [t, fc, fr, c, r, d] = p.s;
    const step = { t: t / 1000, fc, fr, c, r, d: d / 1000 };
    const last = opp.steps[opp.steps.length - 1];
    if (!last || step.t > last.t || (step.t === last.t && (step.c !== last.c || step.r !== last.r))) {
      opp.steps.push(step);
      if (opp.steps.length > 300) opp.steps.splice(0, 100);
    }
    opp.cloak = num(p.ck) != null ? num(p.ck) / 1000 : -1;
    opp.freeze = num(p.fz) != null ? num(p.fz) / 1000 : -1;
    opp.lastMsg = performance.now();
  }

  function sendPos(step) {
    if (ctx.practice) return;
    const s = step || { t: simT ?? 0, fc: me.c, fr: me.r, c: me.c, r: me.r, d: 0 };
    send('pos', {
      n: meN(), s: [Math.round(s.t * 1000), s.fc, s.fr, s.c, s.r, Math.round(s.d * 1000)],
      ck: me.until.cloak > 0 ? Math.round(me.until.cloak * 1000) : 0,
      fz: me.until.freeze > 0 ? Math.round(me.until.freeze * 1000) : 0,
    });
  }

  // ---------- Zeit ----------
  // Spielzeit in Sekunden (vor dem Start negativ), null solange es noch nicht losgeht
  function gameTime(now = performance.now()) {
    const s = st();
    if (s.phase !== 'run') return null;
    if (gameT0 == null) {
      const start = ts(s.start);
      if (Number.isNaN(start)) return null;
      const until = start - ctx.serverNow();
      if (until > 0) return -until / 1000;
      gameT0 = now + until; // ab jetzt läuft die Uhr auf dem Handy weiter
    }
    return (now - gameT0) / 1000;
  }

  // ---------- Steuerung: Steuerkreuz (Daumen darf darauf gleiten) oder Pfeiltasten ----------
  const padPointers = new Map();
  const keys = new Map();
  let queued = null;        // kurz getippt, während die Figur noch läuft: danach diesen Schritt machen
  function inputDir() {
    let d = null;
    for (const v of padPointers.values()) if (v) d = v;   // der zuletzt gedrückte gewinnt
    for (const [k, on] of keys) if (on) d = k;
    return d;
  }
  function padDir(e) {
    const r = pad.getBoundingClientRect();
    const dx = e.clientX - (r.left + r.width / 2), dy = e.clientY - (r.top + r.height / 2);
    if (Math.hypot(dx, dy) < r.width * 0.11) return null;
    return Math.abs(dx) > Math.abs(dy) ? (dx < 0 ? 'left' : 'right') : (dy < 0 ? 'up' : 'down');
  }
  function press(d) { if (d) queued = { d, at: performance.now() }; }
  function padUi() {
    const d = inputDir();
    for (const [k, el] of Object.entries(keyEls)) el.classList.toggle('on', k === d);
  }
  const onPadDown = (e) => {
    const d = padDir(e);
    padPointers.delete(e.pointerId);
    padPointers.set(e.pointerId, d);
    press(d);
    try { pad.setPointerCapture(e.pointerId); } catch { /* egal */ }
    e.preventDefault();
    padUi();
  };
  const onPadMove = (e) => {
    if (!padPointers.has(e.pointerId)) return;
    const d = padDir(e);
    if (d === padPointers.get(e.pointerId)) return;
    padPointers.delete(e.pointerId);
    padPointers.set(e.pointerId, d);
    press(d);
    padUi();
  };
  const onPadUp = (e) => { padPointers.delete(e.pointerId); padUi(); };
  pad.addEventListener('pointerdown', onPadDown);
  pad.addEventListener('pointermove', onPadMove);
  pad.addEventListener('pointerup', onPadUp);
  pad.addEventListener('pointercancel', onPadUp);
  pad.addEventListener('lostpointercapture', onPadUp);
  root.addEventListener('contextmenu', (e) => e.preventDefault());
  const KEYS = { ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right' };
  const keyDown = (e) => {
    const d = KEYS[e.key];
    if (!d) return;
    e.preventDefault();
    if (!e.repeat) press(d);
    keys.delete(d);
    keys.set(d, true);
    padUi();
  };
  const keyUp = (e) => {
    const d = KEYS[e.key];
    if (!d) return;
    e.preventDefault();
    keys.delete(d);
    padUi();
  };
  const release = () => { padPointers.clear(); keys.clear(); queued = null; padUi(); };
  const onVisible = () => { if (document.hidden) release(); };
  window.addEventListener('keydown', keyDown);
  window.addEventListener('keyup', keyUp);
  window.addEventListener('blur', release);
  document.addEventListener('visibilitychange', onVisible);

  // ---------- Größe: Karte so groß wie möglich, darunter das Steuerkreuz ----------
  function fit() {
    const scr = root.closest('.screen');
    const foot = scr && scr.querySelector('.match-foot');
    const padB = scr ? parseFloat(getComputedStyle(scr).paddingBottom) || 0 : 24;
    const below = (foot ? foot.offsetHeight : 34) + 10 + padB + 2;
    const top = canvas.getBoundingClientRect().top + (window.scrollY || 0);
    const availW = root.clientWidth || 300;
    const availH = Math.max(220, window.innerHeight - top - below);
    const padS = Math.round(Math.max(112, Math.min(164, availH * 0.27)));
    const k = Math.max(12, Math.floor(Math.min(availW / E.COLS, (availH - padS - 8) / E.ROWS)));
    const dpr = Math.min(3, window.devicePixelRatio || 1);
    if (k === size.k && dpr === size.dpr && padS === size.pad && size.w) return;
    size = { w: k * E.COLS, h: k * E.ROWS, k, dpr, pad: padS };
    canvas.style.width = size.w + 'px';
    canvas.style.height = size.h + 'px';
    canvas.width = Math.round(size.w * dpr);
    canvas.height = Math.round(size.h * dpr);
    pad.style.setProperty('--pad', padS + 'px');
    bg = null;
    for (const m of msgs) m.lines = null;
  }
  window.addEventListener('resize', fit);

  // ---------- Spiel-Schleife ----------
  function frame(now) {
    if (destroyed) return;
    raf = requestAnimationFrame(frame);
    if (!map) return;
    const t = gameTime(now);
    if (t != null && t >= 0 && !ended && foundAt == null && !timeUp) {
      if (!flags.go) { flags.go = true; lastBeat = -1; }
      simulate(Math.min(t, E.LIMIT));
      announce(t);
    }
    fit();
    // hat doch etwas die Seite verschoben: sofort zurück nach oben
    if (window.scrollY || window.scrollX) window.scrollTo(0, 0);
    draw(t, now);
  }

  // Meine Figur bis zur Spielzeit tEnd weiterrechnen – in kleinen Schritten, damit Nicklas nichts verpasst
  function simulate(tEnd) {
    if (simT == null) simT = tEnd;
    if (tEnd - simT > 60) simT = tEnd - 60;
    while (simT + SIM <= tEnd + 1e-9) {
      simT += SIM;
      if (stopped()) break;
      tickAt(simT);
      if (foundAt != null) break;
    }
    if (tEnd >= E.LIMIT && foundAt == null && !timeUp) {
      timeUp = true;
      say('⏱️ 3 Minuten um – Nicklas hat keinen entdeckt!', 30);
    }
    if (foundAt == null && !stopped() && simT - lastBeat >= BEAT) {
      lastBeat = simT;
      sendPos(me.moving ? me.steps[me.steps.length - 1] : null);
    }
  }

  // Wurde der Gegner entdeckt, rechne ich nur noch bis zum Ende seiner Zehntelsekunde weiter
  // (in derselben Zehntelsekunde entdeckt = unentschieden), danach steht alles still.
  function stopped() {
    return oppFoundMs != null && simT != null && simT * 1000 >= Math.round(oppFoundMs / 100) * 100 + 50;
  }

  function tickAt(t) {
    const held = autoOn ? autopilot(t) : inputDir();
    const q = queued && performance.now() - queued.at < 400 ? queued.d : null;
    const ev = E.update(me, map, t, held || q);
    if (ev === 'step') {
      queued = null;
      const s = me.steps[me.steps.length - 1];
      sendPos(s);
      savePos();
    } else if (ev === 'bump' && !held) queued = null;
    const tile = E.tileOf(me, t);
    pickUp(tile, t);
    if (god || t < me.until.cloak) return;
    if (E.seen(map, E.nicklasAt(map, t), tile.c, tile.r, t, spotSet(t))) onFound(t);
  }

  // Hinweise im Lauf des Spiels (jeder nur einmal)
  function announce(t) {
    const r0 = map.removals[0];
    if (!flags.blink && r0 && t >= r0.t - E.BLINK) {
      flags.blink = true;
      say('⚠️ Blinkende Hindernisse verschwinden gleich!', 2.6);
    }
    if (!flags.faster && t >= E.RAMP_START) {
      flags.faster = true;
      say('⚡ Ab jetzt wird Nicklas immer schneller!', 3.2);
    }
    if (!flags.bottle && map.bottle && !bottleTaken && t >= map.bottle.t) {
      flags.bottle = true;
      say('🍺 Hinter Nicklas ist eine Bierflasche aufgetaucht!', 3);
    }
  }

  // Steht meine Figur auf einer Truhe oder der Bierflasche? (auch wenn sie genau unter mir auftaucht)
  function pickUp(tile, t) {
    for (const ch of E.chestsAt(map, t, takenNow())) {
      if (ch.c === tile.c && ch.r === tile.r) openChest(ch, t);
    }
    const b = map.bottle;
    if (b && !bottleTaken && !bottleTried && t >= b.t && b.c === tile.c && b.r === tile.r && !ctx.practice) {
      bottleTried = true;
      claimBottle(0);
    }
  }

  // Truhen, die (auf diesem Handy) schon weg sind: laut Server, gerade von mir geöffnet oder vom Gegner live gemeldet
  function takenNow() {
    if (!claimed.size) return taken;
    const all = new Map(taken);
    for (const [id, at] of claimed) if (!all.has(id)) all.set(id, at);
    return all;
  }

  function openChest(ch, t) {
    if (claimed.has(ch.id) || taken.has(ch.id)) return;
    claimed.set(ch.id, t);
    opened.push({ ch, t });
    if (ctx.practice) { useChest(ch, t); return; }
    send('chest', { n: meN(), id: ch.id });
    claimChest(ch, 0);
  }

  // Der Server entscheidet, wer zuerst an der Truhe war
  async function claimChest(ch, tries) {
    try {
      const res = await ctx.rpc('hide_chest', { p_chest: ch.id, p_kind: ch.k });
      if (!res) return;
      if (res.match) ctx.apply(res.match, res.now);
      if (ended) return;
      if (res.got) {
        const mine = (st().chests || []).find((x) => x && num(x.id) === ch.id);
        useChest(ch, mine && num(mine.at) != null ? num(mine.at) / 1000 : simT ?? 0);
      } else if (foundAt == null) say(`😬 ${oppName()} war schneller – die Truhe ist weg.`, 2.2);
    } catch (err) {
      if (tries < 2 && !ended && !/unknown_match|not_logged_in|bad_item/.test(String(err && err.message))) {
        setTimeout(() => claimChest(ch, tries + 1), 900);
      }
    }
  }

  // Truhe gehört mir: Wirkung (at = Zeitpunkt laut Server, für das Rampenlicht auf beiden Handys gleich)
  function useChest(ch, at) {
    const k = ch.k, t = simT ?? at;
    if (k === 'turbo' || k === 'cloak') {
      me.until[k] = Math.max(me.until[k], t) + E.DURATION[k];
      say(KIND[k].mine, 2.4);
      if (k === 'cloak') sendPos(null);
      return;
    }
    if (k === 'spot') {
      addSpot({ id: ch.id, at: Math.round(at * 1000), by: meN() });
      say(ctx.practice ? KIND.spot.practice : KIND.spot.mine, 3);
      send('hit', { to: 0, by: meN(), k: 'spot', id: ch.id, at: Math.round(at * 1000) });
      return;
    }
    if (ctx.practice) { say(KIND[k].practice, 2.6); return; }
    seenHits.add(`${k}:${ch.id}`);
    say(KIND[k].sent(oppName()), 2.4);
    send('hit', { to: oppN(), by: meN(), k, id: ch.id, at: Math.round(at * 1000) });
  }

  // Störaktion vom Gegner oder Rampenlicht (live oder über den Server; jede zählt nur einmal)
  function onHit(x) {
    if (!x || !E.KINDS.includes(x.k) || E.SELF_KINDS.includes(x.k) || num(x.id) == null || num(x.at) == null) return;
    if (x.k === 'spot') { addSpot(x); return; }
    if (num(x.to) !== meN()) return;
    const key = `${x.k}:${x.id}`;
    if (seenHits.has(key)) return;
    seenHits.add(key);
    if (!me || ended || foundAt != null) return;
    const t = nowT();
    const dur = E.DURATION[x.k];
    if (t - num(x.at) / 1000 > dur) return; // längst vorbei (z. B. nach dem Neuladen)
    me.until[x.k] = Math.max(me.until[x.k], t + dur);
    say(KIND[x.k].got(oppName()), 2.6);
    if (x.k === 'freeze') sendPos(null);
    buzz(50);
  }

  function addSpot(x) {
    const key = `spot:${x.id}`;
    if (seenHits.has(key) || !map) return;
    seenHits.add(key);
    const at = num(x.at) / 1000;
    spots.push({ id: num(x.id), at, by: num(x.by), ids: E.spotIds(map, num(x.id), at) });
    if (num(x.by) === oppN() && !ended && foundAt == null && nowT() < at + E.DURATION.spot) {
      say(KIND.spot.got(oppName()), 3);
      buzz(40);
    }
  }
  // Hindernisse, die zur Zeit t wegen Rampenlicht nicht schützen
  function spotSet(t) {
    let out = null;
    for (const s of spots) {
      if (t < s.at || t >= s.at + E.DURATION.spot) continue;
      if (!out) out = new Set(s.ids);
      else for (const id of s.ids) out.add(id);
    }
    return out;
  }
  const activeSpot = (t) => spots.find((s) => t >= s.at && t < s.at + E.DURATION.spot) || null;

  // Bierflasche erreicht: der Server entscheidet, wer zuerst da war (das Pop-up kommt dann aus match.js)
  async function claimBottle(tries) {
    if (ended) return;
    try {
      const res = await ctx.rpc('hide_bottle');
      if (res && res.match) ctx.apply(res.match, res.now);
      if (res && !res.got && foundAt == null && !ended) say(`😬 ${oppName()} war schneller an der Flasche.`, 2.2);
    } catch (err) {
      if (tries < 3 && !/unknown_match|not_logged_in/.test(String(err && err.message))) {
        setTimeout(() => claimBottle(tries + 1), 1000);
      }
    }
  }

  // ---------- Entdeckt ----------
  function onFound(t) {
    if (foundAt != null) return;
    foundAt = t;
    queued = null;
    say('😱 Nicklas hat dich entdeckt!', 60);
    buzz([80, 60, 120]);
    if (!ctx.practice) send('found', { n: meN(), ms: Math.round(t * 1000) });
    sendFound();
  }

  // Meine letzten Schritte (für die Zeitlupe beim Gegner): [t ms, von c, von r, nach c, nach r, Dauer ms]
  function recentPath(tf) {
    const s = me.steps;
    let i = s.length - 1;
    while (i > 0 && s[i].t > tf - REPLAY - 1) i--;
    const out = [];
    for (let j = Math.max(0, i); j < s.length; j++) {
      if (s[j].t > tf) break;
      out.push([Math.round(s[j].t * 1000), s[j].fc, s[j].fr, s[j].c, s[j].r, Math.round(s[j].d * 1000)]);
    }
    if (!out.length) out.push([Math.max(0, Math.round(tf * 1000) - 1), me.c, me.r, me.c, me.r, 0]);
    return out.slice(-60);
  }

  // „Entdeckt“ an den Server (bei einem Funkloch immer wieder, bis es klappt)
  async function sendFound() {
    if (foundSent || foundBusy || foundAt == null) return;
    foundBusy = true;
    foundLast = Date.now();
    try {
      const res = await ctx.rpc('hide_found', { p_ms: Math.round(foundAt * 1000), p_path: recentPath(foundAt) });
      foundSent = true;
      if (res && res.match) ctx.apply(res.match, res.now);
    } catch (err) {
      if (/too_early|unknown_match|not_logged_in/.test(String(err && err.message))) foundSent = true;
    } finally {
      foundBusy = false;
    }
  }

  function onOppFound(ms) {
    if (oppFoundMs != null) return;
    oppFoundMs = ms;
    if (!ended && foundAt == null) {
      say(`👀 Nicklas hat ${oppName()} entdeckt!`, 60);
      buzz(60);
    }
  }

  // ---------- Merken über ein Neuladen hinweg ----------
  const posKey = () => `hd:pos:${ctx.match.id}`;
  function savePos() {
    if (ctx.practice) return;
    try { sessionStorage.setItem(posKey(), JSON.stringify({ c: me.c, r: me.r })); } catch { /* egal */ }
  }
  function restorePos() {
    if (ctx.practice) return;
    try {
      const p = JSON.parse(sessionStorage.getItem(posKey()) || 'null');
      if (p && E.canEnter(map, p.c, p.r, 0)) { me.c = me.fc = p.c; me.r = me.fr = p.r; }
    } catch { /* egal */ }
  }

  // ---------- Autopilot (nur lokal zum Testen): läuft zur nächsten Truhe, sonst irgendwohin ----------
  let autoGoal = null;
  function autopilot(t) {
    if (me.moving) return null;
    const chests = E.chestsAt(map, t, takenNow());
    const dist = new Map();
    const q = [[me.c, me.r]];
    dist.set(`${me.c},${me.r}`, null);
    let target = null;
    for (let i = 0; i < q.length && !target; i++) {
      const [c, r] = q[i];
      for (const [d, [dc, dr]] of Object.entries(E.DIRS)) {
        const nc = c + dc, nr = r + dr, key = `${nc},${nr}`;
        if (dist.has(key) || !E.canEnter(map, nc, nr, t)) continue;
        dist.set(key, i === 0 ? d : dist.get(`${c},${r}`));
        q.push([nc, nr]);
        if (chests.some((ch) => ch.c === nc && ch.r === nr)) { target = key; break; }
      }
    }
    if (target) return dist.get(target);
    if (!autoGoal || Math.random() < 0.08) autoGoal = Object.keys(E.DIRS)[Math.floor(Math.random() * 4)];
    return autoGoal;
  }

  // ---------- Zeichnen ----------
  // Was gerade zu sehen ist (im Spiel oder in der Zeitlupe)
  function scene(t, now) {
    if (replay) {
      const at = replay.t0 + Math.min(replay.t1 - replay.t0, ((now - replay.at) / 1000) * SLOW);
      return { t: at, replay: true, flash: at >= replay.t1 - 1e-6, who: replay.losers };
    }
    let tt;
    if (t == null || t < 0) tt = 0;
    else if (foundAt != null) tt = foundAt;
    else if (simT != null) tt = simT;
    else tt = Math.max(0, Math.min(t, E.LIMIT));
    const who = [];
    if (foundAt != null) who.push(meN());
    if (oppFoundMs != null && !ctx.practice) who.push(oppN());
    return { t: tt, replay: false, flash: who.length > 0, who };
  }

  function draw(t, now) {
    const { w, h: H, k, dpr } = size;
    if (!w || !map) return;
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    const sc = scene(t, now);
    const tt = sc.t;
    if (!bg) bg = makeBackground();
    g.drawImage(bg, 0, 0, w, H);
    const see = spotSet(tt);
    const X = (x) => x * k, Y = (y) => y * k;

    // Bierflasche
    const b = map.bottle;
    if (b && tt >= b.t && !bottleTaken) drawBottle(X(b.c + 0.5), Y(b.r + 0.5), k, now / 1000);
    // Truhen (neue funkeln kurz)
    for (const ch of E.chestsAt(map, tt, sc.replay ? taken : takenNow())) {
      drawChest(X(ch.c + 0.5), Y(ch.r + 0.55), k, now / 1000 + ch.id * 0.7, 0);
      const age = tt - ch.t;
      if (ch.t > 0 && age >= 0 && age < 0.9) sparkle(X(ch.c + 0.5), Y(ch.r + 0.5), k, age / 0.9);
    }
    // … und springen auf, wenn man darauf läuft
    for (let i = opened.length - 1; i >= 0; i--) {
      const o = opened[i], age = tt - o.t;
      if (age > 0.9 || age < -0.05) { if (!sc.replay) opened.splice(i, 1); continue; }
      drawChest(X(o.ch.c + 0.5), Y(o.ch.r + 0.55), k, now / 1000, Math.max(0.001, age), KIND[o.ch.k].icon);
    }
    // Hindernisse
    for (const o of map.obst) {
      if (!E.present(o, tt)) continue;
      let alpha = 1;
      if (E.blinking(o, tt)) {
        const left = o.gone - tt;
        alpha = Math.floor(now / (left < 1 ? 90 : 180)) % 2 ? 0.25 : 1;
      }
      const lit = see && see.has(o.id);
      if (lit) alpha = 0.3;
      g.globalAlpha = alpha;
      drawObstacle(o, X(o.c), Y(o.r), k);
      g.globalAlpha = 1;
      if (lit) spotGlow(X(o.c), Y(o.r), k, now);
    }

    // Lichtkegel (unter den Figuren, damit man sie darin gut erkennt)
    const nk = E.nicklasAt(map, tt);
    const red = sc.flash ? 0.55 + 0.45 * Math.abs(Math.sin(now / 160)) : 0;
    drawCone(nk, tt, see, k, red);

    // Figuren
    const myPos = sc.replay ? posFromSteps(meN(), tt) : E.posOf(me, foundAt ?? tt);
    const oppPos = ctx.practice ? null : posFromSteps(oppN(), sc.replay ? tt : tt - 0.12);
    const oppEmoji = (ctx.opponent && ctx.opponent.emoji) || '❔';
    if (oppPos) {
      const cloaked = !sc.replay && tt < opp.cloak;
      g.globalAlpha = cloaked ? 0.2 : 0.45;
      if (!sc.replay && tt < opp.freeze) iceBox(X(oppPos.x), Y(oppPos.y), k);
      emoji(oppEmoji, X(oppPos.x), Y(oppPos.y), 0.8 * k);
      g.globalAlpha = 1;
    }
    if (myPos) {
      let a = 1;
      if (!sc.replay && tt < me.until.cloak) {
        const left = me.until.cloak - tt;
        a = left < 1 ? (Math.floor(now / 80) % 2 ? 0.12 : 0.55) : 0.35;
      }
      g.globalAlpha = a;
      if (!sc.replay && tt < me.until.freeze) iceBox(X(myPos.x), Y(myPos.y), k);
      g.strokeStyle = 'rgba(255, 255, 255, 0.85)';
      g.lineWidth = Math.max(1.5, 0.06 * k);
      g.beginPath(); g.arc(X(myPos.x), Y(myPos.y), 0.47 * k, 0, Math.PI * 2); g.stroke();
      emoji(ctx.me.emoji || '🙂', X(myPos.x), Y(myPos.y), 0.8 * k);
      g.globalAlpha = 1;
      if (!sc.replay && tt < me.until.turbo) speedLines(X(myPos.x), Y(myPos.y), k, now);
    }

    // Nicklas
    g.fillStyle = 'rgba(8, 10, 18, 0.72)';
    g.beginPath(); g.arc(X(nk.x), Y(nk.y), 0.44 * k, 0, Math.PI * 2); g.fill();
    emoji('👀', X(nk.x), Y(nk.y), 0.78 * k);

    // Entdeckt: roter Ring um den, den es erwischt hat
    if (sc.flash) {
      for (const n of sc.who) {
        const p = n === meN() ? myPos : n === oppN() && !sc.replay ? oppPos : posFromSteps(n, tt);
        if (p) caught(X(p.x), Y(p.y), k, now);
      }
    }

    // Nebel (nicht in der Zeitlupe)
    if (!sc.replay && !ended && tt < me.until.fog && myPos) drawFog(X(myPos.x), Y(myPos.y), k, me.until.fog - tt);

    drawHud(t, tt, sc, now, w, H, k, myPos);
  }

  // Strand bei Nacht: Sand mit leichtem Schachbrett und Körnung, dazu die Holzstege
  function makeBackground() {
    const cv = document.createElement('canvas');
    cv.width = canvas.width;
    cv.height = canvas.height;
    const d = cv.getContext('2d');
    const { k, dpr } = size;
    d.setTransform(dpr, 0, 0, dpr, 0, 0);
    d.fillStyle = SAND;
    d.fillRect(0, 0, size.w, size.h);
    const r = E.rng((map.seed ^ 0x5bd1e995) >>> 0);
    for (let row = 0; row < E.ROWS; row++) for (let c = 0; c < E.COLS; c++) {
      const x = c * k, y = row * k;
      if ((row + c) % 2) { d.fillStyle = SAND2; d.fillRect(x, y, k, k); }
      if (map.steg.has(row * E.COLS + c)) {
        d.fillStyle = PLANK;
        d.fillRect(x + 0.06 * k, y, 0.88 * k, k);
        d.strokeStyle = PLANK_LINE;
        d.lineWidth = Math.max(1, 0.04 * k);
        for (let i = 1; i < 4; i++) {
          d.beginPath(); d.moveTo(x + 0.06 * k, y + (i * k) / 4); d.lineTo(x + 0.94 * k, y + (i * k) / 4); d.stroke();
        }
      }
      d.fillStyle = 'rgba(255, 255, 255, 0.045)';
      for (let i = 0; i < 4; i++) {
        d.beginPath(); d.arc(x + r() * k, y + r() * k, Math.max(0.6, 0.025 * k), 0, Math.PI * 2); d.fill();
      }
    }
    return cv;
  }

  // Hindernisse: Strandkorb, Bierkiste, Dünengras (gedämpfte Nachtfarben)
  function drawObstacle(o, x, y, k) {
    if (o.k === 'korb') {
      g.fillStyle = '#4b5368';
      roundRect(x + 0.12 * k, y + 0.36 * k, 0.76 * k, 0.56 * k, 0.08 * k); g.fill();
      // Haube mit Streifen
      g.save();
      g.beginPath();
      g.moveTo(x + 0.08 * k, y + 0.52 * k);
      g.lineTo(x + 0.08 * k, y + 0.3 * k);
      g.quadraticCurveTo(x + 0.08 * k, y + 0.06 * k, x + 0.5 * k, y + 0.06 * k);
      g.quadraticCurveTo(x + 0.92 * k, y + 0.06 * k, x + 0.92 * k, y + 0.3 * k);
      g.lineTo(x + 0.92 * k, y + 0.52 * k);
      g.closePath();
      g.clip();
      for (let i = 0; i < 6; i++) {
        g.fillStyle = i % 2 ? '#3a4562' : '#8b95ab';
        g.fillRect(x + 0.08 * k + (i * 0.84 * k) / 6, y, (0.84 * k) / 6 + 0.5, k);
      }
      g.restore();
      g.fillStyle = '#151a28';
      roundRect(x + 0.22 * k, y + 0.34 * k, 0.56 * k, 0.24 * k, 0.06 * k); g.fill();
      g.fillStyle = '#5a4b38';
      g.fillRect(x + 0.12 * k, y + 0.84 * k, 0.76 * k, 0.08 * k);
    } else if (o.k === 'kiste') {
      g.fillStyle = '#5b3a29';
      roundRect(x + 0.1 * k, y + 0.16 * k, 0.8 * k, 0.74 * k, 0.07 * k); g.fill();
      g.strokeStyle = '#2f1d14';
      g.lineWidth = Math.max(1, 0.04 * k);
      g.strokeRect(x + 0.16 * k, y + 0.22 * k, 0.68 * k, 0.62 * k);
      g.beginPath(); g.moveTo(x + 0.5 * k, y + 0.22 * k); g.lineTo(x + 0.5 * k, y + 0.84 * k); g.stroke();
      g.beginPath(); g.moveTo(x + 0.16 * k, y + 0.53 * k); g.lineTo(x + 0.84 * k, y + 0.53 * k); g.stroke();
      // Kronkorken
      for (let i = 0; i < 3; i++) for (let j = 0; j < 2; j++) {
        const cx = x + (0.29 + i * 0.21) * k, cy = y + (0.37 + j * 0.31) * k;
        g.fillStyle = '#1d140e';
        g.beginPath(); g.arc(cx, cy, 0.085 * k, 0, Math.PI * 2); g.fill();
        g.fillStyle = '#b8923f';
        g.beginPath(); g.arc(cx, cy, 0.06 * k, 0, Math.PI * 2); g.fill();
      }
    } else {
      // Dünengras auf einem kleinen Sandhügel
      g.fillStyle = '#3b4154';
      g.beginPath(); g.ellipse(x + 0.5 * k, y + 0.78 * k, 0.46 * k, 0.2 * k, 0, 0, Math.PI * 2); g.fill();
      g.strokeStyle = '#6e8a5c';
      g.lineWidth = Math.max(1.2, 0.06 * k);
      g.lineCap = 'round';
      const blades = [[-0.3, -0.5], [-0.2, -0.7], [-0.08, -0.62], [0.02, -0.8], [0.12, -0.6], [0.22, -0.72], [0.32, -0.45]];
      for (const [dx, dy] of blades) {
        const bx = x + (0.5 + dx * 0.9) * k, by = y + 0.76 * k;
        g.beginPath();
        g.moveTo(bx, by);
        g.quadraticCurveTo(bx + dx * 0.25 * k, by + dy * 0.5 * k, bx + dx * 0.55 * k, by + dy * k);
        g.stroke();
      }
      g.lineCap = 'butt';
    }
  }

  // Rampenlicht: Hindernis leuchtet und ist durchsichtig
  function spotGlow(x, y, k, now) {
    const p = 0.6 + 0.4 * Math.sin(now / 120);
    g.strokeStyle = `rgba(255, 244, 190, ${0.75 * p + 0.25})`;
    g.lineWidth = Math.max(1.5, 0.07 * k);
    g.setLineDash([0.16 * k, 0.1 * k]);
    roundRect(x + 0.08 * k, y + 0.08 * k, 0.84 * k, 0.84 * k, 0.12 * k);
    g.stroke();
    g.setLineDash([]);
    g.fillStyle = `rgba(255, 240, 170, ${0.16 * p})`;
    g.fill();
  }

  // Lichtkegel: an Hindernissen hört das Licht auf (dahinter ist man sicher). red > 0: blitzt rot
  function drawCone(nk, t, see, k, red) {
    const N = 40;
    g.beginPath();
    g.moveTo(nk.x * k, nk.y * k);
    for (let i = 0; i <= N; i++) {
      const a = nk.a - E.CONE_HALF + (2 * E.CONE_HALF * i) / N;
      const d = E.rayLen(map, nk.x, nk.y, a, E.CONE_R, t, see);
      g.lineTo((nk.x + Math.cos(a) * d) * k, (nk.y + Math.sin(a) * d) * k);
    }
    g.closePath();
    const gr = g.createRadialGradient(nk.x * k, nk.y * k, 0.3 * k, nk.x * k, nk.y * k, E.CONE_R * k);
    if (red) {
      gr.addColorStop(0, `rgba(255, 70, 60, ${0.8 * red})`);
      gr.addColorStop(1, `rgba(255, 40, 40, ${0.4 * red})`);
    } else {
      // kräftiges Gelb, das den dunklen Strand aufhellt (wie eine Taschenlampe)
      gr.addColorStop(0, 'rgba(255, 238, 110, 0.95)');
      gr.addColorStop(0.55, 'rgba(255, 222, 70, 0.66)');
      gr.addColorStop(1, 'rgba(255, 206, 50, 0.34)');
    }
    g.save();
    if (!red) g.globalCompositeOperation = 'screen';
    g.fillStyle = gr;
    g.fill();
    g.restore();
    g.strokeStyle = red ? `rgba(255, 90, 80, ${0.9 * red})` : 'rgba(255, 228, 110, 0.7)';
    g.lineWidth = Math.max(1, 0.035 * k);
    g.stroke();
  }

  function caught(x, y, k, now) {
    const p = 0.5 + 0.5 * Math.abs(Math.sin(now / 160));
    g.strokeStyle = `rgba(255, 60, 60, ${0.6 + 0.4 * p})`;
    g.lineWidth = Math.max(2, 0.1 * k);
    g.beginPath(); g.arc(x, y, (0.55 + 0.1 * p) * k, 0, Math.PI * 2); g.stroke();
    g.font = `900 ${0.34 * k}px ${TEXT_FONT}`;
    g.textAlign = 'center';
    g.textBaseline = 'bottom';
    const label = 'ENTDECKT!';
    const tw = g.measureText(label).width + 0.3 * k;
    const ly = Math.max(0.5 * k, y - 0.62 * k);
    g.fillStyle = 'rgba(200, 20, 20, 0.92)';
    roundRect(x - tw / 2, ly - 0.42 * k, tw, 0.46 * k, 0.12 * k); g.fill();
    g.fillStyle = '#fff';
    g.fillText(label, x, ly - 0.02 * k);
  }

  function drawFog(x, y, k, left) {
    const a = Math.max(0, Math.min(1, left / 0.4, (E.DURATION.fog - left) / 0.3));
    if (!fogCv) fogCv = document.createElement('canvas');
    if (fogCv.width !== canvas.width || fogCv.height !== canvas.height) {
      fogCv.width = canvas.width;
      fogCv.height = canvas.height;
    }
    const d = fogCv.getContext('2d');
    d.setTransform(size.dpr, 0, 0, size.dpr, 0, 0);
    d.globalCompositeOperation = 'source-over';
    d.clearRect(0, 0, size.w, size.h);
    d.fillStyle = `rgba(150, 158, 175, ${0.97 * a})`;
    d.fillRect(0, 0, size.w, size.h);
    d.globalCompositeOperation = 'destination-out';
    const R = 1.7 * k;
    const gr = d.createRadialGradient(x, y, R * 0.55, x, y, R);
    gr.addColorStop(0, 'rgba(0, 0, 0, 1)');
    gr.addColorStop(1, 'rgba(0, 0, 0, 0)');
    d.fillStyle = gr;
    d.beginPath(); d.arc(x, y, R, 0, Math.PI * 2); d.fill();
    g.drawImage(fogCv, 0, 0, size.w, size.h);
  }

  function speedLines(x, y, k, now) {
    g.strokeStyle = 'rgba(255, 255, 255, 0.5)';
    g.lineWidth = Math.max(1, 0.04 * k);
    for (let i = 0; i < 3; i++) {
      const o = ((now / 90 + i * 0.33) % 1) * 0.25 * k;
      g.beginPath(); g.moveTo(x - 0.55 * k - o, y - 0.2 * k + i * 0.2 * k); g.lineTo(x - 0.75 * k - o, y - 0.2 * k + i * 0.2 * k); g.stroke();
    }
  }

  function iceBox(x, y, k) {
    g.fillStyle = 'rgba(165, 216, 255, 0.6)';
    roundRect(x - 0.48 * k, y - 0.48 * k, 0.96 * k, 0.96 * k, 0.16 * k);
    g.fill();
  }

  function sparkle(x, y, k, p) {
    g.fillStyle = `rgba(255, 220, 110, ${1 - p})`;
    for (let i = 0; i < 6; i++) {
      const a = (i / 6) * Math.PI * 2, d = (0.2 + 0.6 * p) * k;
      g.beginPath(); g.arc(x + Math.cos(a) * d, y + Math.sin(a) * d, 0.05 * k, 0, Math.PI * 2); g.fill();
    }
  }

  // Bierflasche mit goldenem Leuchten (ohne Bild – falls es noch lädt – ein Bier-Emoji)
  function drawBottle(X, Y, k, at) {
    const R = 0.62 * k, pulse = 0.75 + 0.25 * Math.sin(at * 3.1);
    const gr = g.createRadialGradient(X, Y, 0, X, Y, R);
    gr.addColorStop(0, `rgba(255, 214, 90, ${0.8 * pulse})`);
    gr.addColorStop(0.6, `rgba(255, 190, 40, ${0.3 * pulse})`);
    gr.addColorStop(1, 'rgba(255, 190, 40, 0)');
    g.fillStyle = gr;
    g.beginPath(); g.arc(X, Y, R, 0, Math.PI * 2); g.fill();
    const img = beerImage(), bh = 0.8 * k, bw = bh / BEER_RATIO;
    if (img) g.drawImage(img, X - bw / 2, Y - bh / 2, bw, bh);
    else {
      g.font = `${0.7 * k}px ${EMOJI_FONT}`;
      g.textAlign = 'center';
      g.textBaseline = 'middle';
      g.fillText('🍺', X, Y);
    }
  }

  // Schatztruhe (dunkel mit Gold und Leuchten). open > 0: springt gerade auf (Sekunden)
  function drawChest(X, Y, k, glowT, open, icon) {
    const OPEN = 0.9;
    const p = open ? Math.min(1, open / OPEN) : 0;
    const fade = open ? Math.max(0, 1 - Math.max(0, p - 0.55) / 0.45) : 1;
    const pulse = open ? 1 + p : 0.78 + 0.22 * Math.sin(glowT * 3.4);
    const R = (open ? 0.6 + 0.6 * p : 0.58) * k;
    const gr = g.createRadialGradient(X, Y, 0, X, Y, R);
    gr.addColorStop(0, `rgba(255, 214, 90, ${Math.min(1, 0.75 * pulse) * fade})`);
    gr.addColorStop(0.55, `rgba(255, 190, 40, ${0.28 * pulse * fade})`);
    gr.addColorStop(1, 'rgba(255, 190, 40, 0)');
    g.fillStyle = gr;
    g.beginPath(); g.arc(X, Y, R, 0, Math.PI * 2); g.fill();
    g.globalAlpha = fade;
    const w = 0.58 * k, bh = 0.32 * k, top = Y - 0.08 * k;
    g.fillStyle = '#2b1d12';
    roundRect(X - w / 2, top, w, bh, 0.06 * k); g.fill();
    g.fillStyle = GOLD;
    g.fillRect(X - w / 2, top + bh * 0.42, w, 0.04 * k);
    roundRect(X - 0.06 * k, top + 0.03 * k, 0.12 * k, 0.15 * k, 0.03 * k); g.fill();
    g.save();
    g.translate(X - w / 2 - 0.02 * k, top);
    if (open) g.rotate(-Math.min(1, open / 0.18) * 1.95);
    const lw = w + 0.04 * k;
    g.fillStyle = '#2b1d12';
    g.beginPath();
    g.moveTo(0, 0);
    g.quadraticCurveTo(0, -0.21 * k, lw / 2, -0.21 * k);
    g.quadraticCurveTo(lw, -0.21 * k, lw, 0);
    g.closePath();
    g.fill();
    g.fillStyle = GOLD;
    g.fillRect(0, -0.045 * k, lw, 0.045 * k);
    g.restore();
    g.globalAlpha = 1;
    if (!open) return;
    const ease = 1 - (1 - p) * (1 - p);
    g.globalAlpha = p < 0.6 ? 1 : Math.max(0, 1 - (p - 0.6) / 0.4);
    g.font = `${(0.3 + 0.35 * ease) * k}px ${EMOJI_FONT}`;
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    g.fillText(icon || '✨', X, top - 0.2 * k - ease * 0.8 * k);
    g.globalAlpha = 1;
  }

  function roundRect(x, y, w, hh, r) {
    g.beginPath();
    if (g.roundRect) g.roundRect(x, y, w, hh, r);
    else g.rect(x, y, w, hh);
  }

  function emoji(e, X, Y, px) {
    const img = customEmojiImage(e, LIGHT_INK);
    if (img) { g.drawImage(img, X - px / 2, Y - px / 2, px, px); return; }
    g.font = `${px}px ${EMOJI_FONT}`;
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    g.fillStyle = LIGHT_INK;
    g.fillText(e, X, Y + px * 0.06);
  }

  // Text in höchstens zwei Zeilen
  function splitLines(text, maxW) {
    if (g.measureText(text).width <= maxW) return [text];
    const words = text.split(' ');
    let best = [text], bestW = Infinity;
    for (let i = 1; i < words.length; i++) {
      const a = words.slice(0, i).join(' '), b = words.slice(i).join(' ');
      const wd = Math.max(g.measureText(a).width, g.measureText(b).width);
      if (wd < bestW) { bestW = wd; best = [a, b]; }
    }
    return best;
  }

  function pill(text, x, y, k, { bgc = 'rgba(8, 10, 18, 0.72)', fg = '#fff', fs = 0.42, align = 'left', weight = 800 } = {}) {
    g.font = `${weight} ${fs * k}px ${TEXT_FONT}`;
    const tw = g.measureText(text).width, ph = fs * 1.5 * k, pw = tw + 0.4 * k;
    const left = align === 'left' ? x : align === 'right' ? x - pw : x - pw / 2;
    g.fillStyle = bgc;
    roundRect(left, y, pw, ph, ph / 2); g.fill();
    g.fillStyle = fg;
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    g.fillText(text, left + pw / 2, y + ph / 2 + 0.02 * k);
    return pw;   // Breite
  }

  function drawHud(t, tt, sc, now, w, H, k, myPos) {
    const edge = 0.15 * k;
    if (sc.replay) {
      pill('🔍 Enthüllung · Zeitlupe', w / 2, edge, k, { align: 'center', bgc: 'rgba(250, 248, 240, 0.94)', fg: '#111' });
      return;
    }
    // Uhr (die letzten 30 Sekunden als Countdown)
    if (t != null && t >= 0) {
      const shown = foundAt ?? Math.min(tt, E.LIMIT);
      const late = foundAt == null && oppFoundMs == null && shown > E.LIMIT - 30;
      const cw = pill(late ? `noch ${clock(Math.ceil(E.LIMIT - shown))}` : clock(shown), edge, edge, k,
        { bgc: late ? 'rgba(200, 30, 30, 0.85)' : 'rgba(8, 10, 18, 0.72)' });
      // daneben das Tempo von Nicklas (ab 0:20): „⚡ 1,4×“
      if (foundAt == null && !ended && E.rampStep(Math.min(tt, E.LIMIT)) > 0) {
        pill(`⚡ ${tempoText(Math.min(tt, E.LIMIT))}`, edge + cw + 0.12 * k, edge, k, { bgc: 'rgba(255, 212, 59, 0.92)', fg: '#111' });
      }
    }
    // eigene Wirkungen
    if (t != null && t >= 0 && foundAt == null && !ended) {
      const icons = [];
      for (const kind of ['turbo', 'cloak', 'freeze', 'swap', 'fog']) {
        if (tt < me.until[kind]) icons.push(`${KIND[kind].icon}${Math.ceil(me.until[kind] - tt)}`);
      }
      if (icons.length) pill(icons.join(' '), w - edge, edge, k, { align: 'right', weight: 700 });
    }
    // Warten / Countdown
    const s = st();
    let big = null, small = null;
    if (!ended) {
      if (s.phase === 'wait') small = `Warte auf ${oppName()} …`;
      else if (t != null && t < 0) {
        if (-t > 3) small = 'Gleich geht’s los …';
        else big = String(Math.ceil(-t));
      } else if (t != null && t < 0.8) big = 'LOS!';
    }
    if (big || small) {
      g.fillStyle = 'rgba(8, 10, 18, 0.72)';
      g.fillRect(0, H * 0.33, w, H * 0.27);
      g.fillStyle = '#fff';
      g.textAlign = 'center';
      g.textBaseline = 'middle';
      if (big) { g.font = `900 ${2.2 * k}px ${TEXT_FONT}`; g.fillText(big, w / 2, H * 0.44); }
      else { g.font = `800 ${0.6 * k}px ${TEXT_FONT}`; g.fillText(small, w / 2, H * 0.43, w - 0.6 * k); }
      if (big !== 'LOS!') {
        g.font = `600 ${0.36 * k}px ${TEXT_FONT}`;
        g.fillText('Versteck dich vor dem Lichtkegel – Pfeile unten', w / 2, H * 0.54, w - 0.4 * k);
      }
    }
    // Rampenlicht (deutlich auf beiden Handys) und Meldungen – dort, wo meine Figur gerade nicht ist,
    // damit sie nichts verdecken: Figur in der unteren Hälfte -> oben, sonst unten
    for (let i = msgs.length - 1; i >= 0; i--) if (msgs[i].until < now) msgs.splice(i, 1);
    const boxes = [];
    const sp = !ended && foundAt == null ? activeSpot(tt) : null;
    if (sp) {
      const who = sp.by === meN() ? 'von dir' : `von ${oppName()}`;
      const left = Math.ceil(sp.at + E.DURATION.spot - tt);
      boxes.push({ spot: ctx.practice ? `🔦 Rampenlicht · ${left}` : `🔦 Rampenlicht ${who} · ${left}`, h: 0.63 * k });
    }
    g.font = `700 ${0.4 * k}px ${TEXT_FONT}`;
    const lineH = 0.52 * k;
    for (const m of msgs) {
      if (!m.lines) m.lines = splitLines(m.text, w - 1.2 * k);
      const tw = Math.min(w - 0.4 * k, Math.max(...m.lines.map((l) => g.measureText(l).width)) + 0.6 * k);
      boxes.push({ m, tw, h: m.lines.length * lineH + 0.3 * k });
    }
    if (!boxes.length) return;
    const gap = 0.14 * k;
    const total = boxes.reduce((a, b) => a + b.h, 0) + gap * (boxes.length - 1);
    const top = !myPos || myPos.y > E.ROWS * 0.45;
    let y = top ? edge + 0.75 * k : H - edge - total;
    for (const b of boxes) {
      if (b.spot) {
        pill(b.spot, w / 2, y, k, { align: 'center', bgc: 'rgba(255, 236, 150, 0.95)', fg: '#111' });
      } else {
        g.font = `700 ${0.4 * k}px ${TEXT_FONT}`;
        g.textAlign = 'center';
        g.textBaseline = 'middle';
        g.fillStyle = 'rgba(250, 248, 240, 0.94)';
        roundRect(w / 2 - b.tw / 2, y, b.tw, b.h, 0.22 * k); g.fill();
        g.fillStyle = '#111';
        b.m.lines.forEach((l, i) => g.fillText(l, w / 2, y + 0.15 * k + lineH * (i + 0.5), w - 0.8 * k));
      }
      y += b.h + gap;
    }
  }

  // Position eines Spielers zur Zeit t aus seinen Schritten (ich: meine eigenen; Gegner: live oder vom Server)
  function posFromSteps(n, t) {
    if (n === meN()) return E.posFromSteps(me.steps, t, { x: me.c + 0.5, y: me.r + 0.5 });
    const path = st()['path' + n];
    let steps = opp.steps;
    if (Array.isArray(path) && path.length && (replay || !steps.length)) {
      steps = path.filter((s) => Array.isArray(s) && s.length === 6)
        .map(([tm, fc, fr, c, r, d]) => ({ t: tm / 1000, fc, fr, c, r, d: d / 1000 }));
    }
    // noch keine Meldung vom Gegner: am Anfang steht er auf dem Startplatz, sonst (z. B. nach dem
    // Neuladen) erst zeigen, wenn er sich meldet
    if (!steps.length) return ctx.practice || t > 1 ? null : { x: E.START.c + 0.5, y: E.START.r + 0.5 };
    return E.posFromSteps(steps, t, null);
  }

  // ---------- Zeitlupe am Ende ----------
  function startReplay(m) {
    const s = m.state || {};
    if (!['win', 'draw'].includes(m.end_reason)) return;
    const f = { 1: num(s.f1), 2: num(s.f2) };
    let losers;
    if (m.is_draw) losers = [1, 2].filter((n) => f[n] != null);
    else losers = [m.winner === m.p1 ? 2 : 1].filter((n) => f[n] != null);
    if (!losers.length) return;
    const t1 = Math.max(...losers.map((n) => f[n] / 1000));
    replay = { t0: Math.max(0, t1 - REPLAY), t1, at: performance.now(), losers };
  }
  const replayMs = () => (replay ? Math.round(((replay.t1 - replay.t0) / SLOW + HOLD) * 1000) : 0);

  // ---------- Daten vom Server ----------
  function sync(m) {
    const s = m.state || {};
    if (s.seed != null && seed !== s.seed) {
      seed = s.seed;
      map = E.makeMap(Number(s.seed), { bottle: !!(s.bottle && typeof s.bottle === 'object') });
      me = E.newPlayer();
      if (s.phase === 'run') restorePos();
      if (!chan && m.status === 'active' && !ctx.practice) openChannel(m.id);
      if (!raf) { fit(); raf = requestAnimationFrame(frame); }
    }
    if (!map) return;
    if (m.status === 'active' && s.phase === 'wait' && !readySent && !ctx.practice) {
      readySent = true;
      ctx.call('hide_ready').then((res) => { if (!res) setTimeout(() => { readySent = false; }, 1500); });
    }
    for (const c of Array.isArray(s.chests) ? s.chests : []) {
      if (!c || num(c.id) == null || taken.has(num(c.id))) continue;
      taken.set(num(c.id), (num(c.at) ?? 0) / 1000);
    }
    for (const x of Array.isArray(s.hits) ? s.hits : []) onHit(x);
    if (s.bottle && typeof s.bottle === 'object' && s.bottle.by != null) bottleTaken = true;
    const mine = num(s['f' + meN()]), theirs = num(s['f' + oppN()]);
    if (mine != null && foundAt == null) { foundAt = mine / 1000; foundSent = true; }
    if (theirs != null) onOppFound(theirs);
    if (m.status !== 'active' && !ended) {
      ended = true;
      msgs.length = 0;
      pad.classList.add('off');
      release();
      closeChannel();
      startReplay(m);
    }
  }

  function updateStatus(m) {
    let text = '';
    if (m && m.status === 'active' && map) {
      const t = gameTime();
      if (st().phase === 'wait' || t == null || t < 0) text = 'Gleich geht’s los …';
      else if (foundAt != null) text = 'Entdeckt! Gleich kommt das Ergebnis …';
      else if (oppFoundMs != null) text = `${oppName()} wurde entdeckt!`;
      else if (timeUp) text = '3 Minuten um – gleich kommt das Ergebnis …';
      else if (t < 4) text = 'Los! Versteck dich vor Nicklas.';
      else if (t >= E.RAMP_START) text = `⚡ Nicklas wird immer schneller (${tempoText(t)})`;
      else text = 'Bleib aus dem Lichtkegel!';
    }
    if (statusEl.textContent !== text) statusEl.textContent = text;
  }

  if (AUTO) {
    // Test-Zugang (nur lokal mit Autopilot)
    window.__hide = {
      get map() { return map; }, get me() { return me; }, get simT() { return simT; }, get foundAt() { return foundAt; },
      get oppFoundMs() { return oppFoundMs; }, get ended() { return ended; }, get chanOk() { return chanOk; },
      get replay() { return replay; }, get bottleTaken() { return bottleTaken; }, get timeUp() { return timeUp; },
      opp, log, taken, spots, gameTime: () => gameTime(), dir: () => inputDir(),
      set god(v) { god = !!v; }, set auto(v) { autoOn = !!v; },
      nicklas: (t) => E.nicklasAt(map, t ?? simT ?? 0),
      // auf ein Kästchen springen (wie hingelaufen)
      goto(c, r) {
        if (!map || !E.canEnter(map, c, r, simT ?? 0)) return false;
        const t = simT ?? 0;
        me.steps.push({ t, fc: me.c, fr: me.r, c, r, d: 0 });
        me.c = me.fc = c; me.r = me.fr = r; me.moving = false;
        sendPos(me.steps[me.steps.length - 1]);
        savePos();
        return true;
      },
      // ein Kästchen suchen, das Nicklas gerade sieht, und dorthin springen
      expose() {
        const t = simT ?? 0, nk = E.nicklasAt(map, t + 0.05);
        for (let r = 0; r < E.ROWS; r++) for (let c = 0; c < E.COLS; c++) {
          if (!E.canEnter(map, c, r, t) || Math.hypot(c + 0.5 - nk.x, r + 0.5 - nk.y) < 1.2) continue;
          if (E.seen(map, nk, c, r, t + 0.05, spotSet(t + 0.05))) { god = false; return this.goto(c, r) && [c, r]; }
        }
        return false;
      },
      chests: () => E.chestsAt(map, simT ?? 0, takenNow()).map((c) => ({ ...c })),
      // die Uhr vorstellen (der Test verschiebt den Start auch in der Datenbank)
      shift(sec) { if (gameT0 != null) gameT0 -= sec * 1000; },
      // Störaktion bekommen (wie vom Gegner) bzw. eigene Wirkung einschalten – zum Ansehen
      recv(k) { onHit({ to: meN(), by: oppN(), k, id: 900 + log.length, at: Math.round((simT ?? 0) * 1000) }); },
      give(k) { me.until[k] = (simT ?? 0) + E.DURATION[k]; },
    };
  }

  return {
    reviewable: false,
    isStale: (old, row) => (Number(row.state.seq) || 0) < (Number(old.state.seq) || 0),
    showTimer: () => false,
    resultDelay: () => (replay ? replayMs() + 150 : 900),
    bottleDelay: () => 0,
    resultInfo(m) {
      const s = m.state || {};
      if (m.end_reason === 'time') return 'Nach 3 Minuten hat Nicklas keinen von euch entdeckt.';
      const mine = num(s['f' + meN()]), theirs = num(s['f' + oppN()]);
      if (m.is_draw && mine != null && theirs != null) {
        return `Nicklas hat euch beide in derselben Zehntelsekunde entdeckt (nach ${hiddenText(Math.max(mine, theirs))}).`;
      }
      if (m.end_reason !== 'win') return '';
      if (m.winner === ctx.me.id && theirs != null) return `Nicklas hat ${oppName()} nach ${hiddenText(theirs)} entdeckt – so lange warst du versteckt.`;
      if (mine != null) return `Nicklas hat dich nach ${hiddenText(mine)} entdeckt.`;
      return '';
    },
    status(m) {
      updateStatus(m);
      return statusEl;
    },
    render(m) {
      sync(m);
    },
    tick(m) {
      updateStatus(m);
      if (m.status !== 'active' || !map) return;
      const now = Date.now();
      const s = m.state;
      const t = gameTime();
      // öfter beim Server nachfragen, wenn es spannend wird
      const often = s.phase === 'wait' || foundAt != null || oppFoundMs != null || timeUp || (t != null && t > E.LIMIT - 2);
      if (often && now - lastPoll > 1000) { lastPoll = now; ctx.refresh(); }
      if (foundAt != null && !foundSent && now - foundLast > 1500) sendFound();
    },
    destroy() {
      destroyed = true;
      if (raf) cancelAnimationFrame(raf);
      closeChannel();
      window.removeEventListener('resize', fit);
      window.removeEventListener('keydown', keyDown);
      window.removeEventListener('keyup', keyUp);
      window.removeEventListener('blur', release);
      document.removeEventListener('visibilitychange', onVisible);
      document.documentElement.classList.remove('hd-lock');
      if (AUTO) delete window.__hide;
    },
  };
}

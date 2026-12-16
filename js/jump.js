// Hüpf-Rennen – Spielansicht (Rahmen, Ergebnis, Aufgeben usw. kommen aus match.js)
// Ablauf: warten, bis beide die Strecke geladen haben → Countdown 3-2-1 → Rennen bis ins Ziel.
// Strecke und Physik stecken in jump-engine.js. Die Figur des Gegners kommt live über einen
// Funk-Kanal; hakt der, gibt es den Fortschritt und die Störaktionen trotzdem über den Server.
import { sb } from './core.js';
import { h, ts, raceSecs } from './ui.js';
import { sabresImage, SABRES_RATIO, raceFlagImage, customEmojiImage, customEmojiFoot, beerImage, BEER_RATIO } from './brand.js';
import * as E from './jump-engine.js';
import { foundEgg } from './eggs.js';

const STEP = 1 / 120;                 // Rechenschritt der Physik (s)
const SEND_POS = 0.125;               // so oft geht meine Position an den Gegner (s)
const SEND_HEIGHT = 2.5;              // so oft meldet das Handy die Höhe an den Server (s)
const LIMIT = 180;                    // nach 3 Minuten ist Schluss
const PAPER = '#fbfaf6';
const INK = '#111';
const GOLD = '#f2c94c';
const OPEN_TIME = 0.9;                // so lange springt eine Truhe auf (s)
const EMOJI_FONT = '"Apple Color Emoji", "Segoe UI Emoji", "Noto Color Emoji", sans-serif';
const TEXT_FONT = '-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif';
// Nur zum Testen auf dem eigenen Rechner: der Computer steuert (nie auf der echten Seite)
const AUTO = /^(localhost|127\.0\.0\.1)$/.test(location.hostname) && localStorage.getItem('sc_autopilot') === '1';
const WRAPS = 10;
// Eigentor-Wahrscheinlichkeit (zum Testen lokal einstellbar)
const ownGoalChance = () => (AUTO && localStorage.getItem('sc_owngoal') != null ? Number(localStorage.getItem('sc_owngoal')) : E.OWN_GOAL);

// Inhalt der Schatztruhen (practice: Text beim Üben, da gibt es keinen Gegner; self: Text beim Eigentor)
const KIND = {
  freeze: { icon: '❄️', name: 'das Einfrieren', sent: (o) => `❄️ ${o} hängt 2 Sekunden fest!`, got: (o) => `❄️ ${o} hat dich eingefroren!`,
    self: '❄️ Du hast dich selbst eingefroren!', practice: '❄️ Einfrieren – im Rennen hängt dein Gegner jetzt 2 s fest' },
  ink:    { icon: '🖋️', name: 'den Tintenklecks', sent: (o) => `🖋️ Tintenklecks für ${o}!`, got: (o) => `🖋️ Tintenklecks von ${o}!`,
    self: '🖋️ Die Tinte ist bei dir gelandet!', practice: '🖋️ Tintenklecks – im Rennen sieht dein Gegner 3 s fast nichts' },
  swap:   { icon: '🔄', name: 'das Vertauschen', sent: (o) => `🔄 ${o} lenkt jetzt verkehrt herum!`, got: (o) => `🔄 ${o} hat links und rechts vertauscht!`,
    self: '🔄 Bei dir sind jetzt links und rechts vertauscht!', practice: '🔄 Vertauschen – im Rennen lenkt dein Gegner 4 s verkehrt herum' },
  heavy:  { icon: '🪨', name: 'das Schwer-Machen', sent: (o) => `🪨 ${o} ist jetzt schwer!`, got: (o) => `🪨 ${o} hat dich schwer gemacht!`,
    self: '🪨 Jetzt bist du selbst schwer!', practice: '🪨 Schwer – im Rennen springt dein Gegner 4 s nur ⅔ so hoch' },
  wind:   { icon: '🌬️', name: 'den Windstoß', sent: (o) => `🌬️ Windstoß für ${o}!`, got: (o) => `🌬️ ${o} hat dir einen Windstoß geschickt!`,
    self: '🌬️ Der Windstoß erwischt dich selbst!', practice: '🌬️ Windstoß – im Rennen weht es deinen Gegner 3 s zur Seite' },
  dark:   { icon: '🔦', name: 'das Licht-aus', sent: (o) => `🔦 Bei ${o} geht das Licht aus!`, got: (o) => `🔦 ${o} hat dir das Licht ausgemacht!`,
    self: '🔦 Bei dir geht das Licht aus!', practice: '🔦 Licht aus – im Rennen sieht dein Gegner 3 s nur noch einen Lichtkreis' },
  trap:   { icon: '💣', name: 'die Falltür', sent: (o) => `💣 Falltür für ${o}!`, got: (o) => `💣 ${o} hat dir eine Falltür gestellt – deine nächste Plattform bricht weg!`,
    self: '💣 Deine eigene nächste Plattform bricht weg!', practice: '💣 Falltür – im Rennen bricht die nächste Plattform deines Gegners weg' },
  shield: { icon: '🛡️', name: 'Schild', sent: () => '🛡️ Schild! Die nächste Störaktion prallt ab.',
    practice: '🛡️ Schild! Die nächste Störaktion prallt ab.' },
  jet:    { icon: '🚀', name: 'Mini-Jetpack', sent: () => '🚀 Mini-Jetpack! Ab nach oben!', practice: '🚀 Mini-Jetpack! Ab nach oben!' },
};
const TRAP_TEXT = {
  door: '💣 Falltür! Die Plattform bricht weg.',
  spring: '💥 Die Feder war eine Falle!',
  crumble: '💥 Die Plattform war morsch!',
};

const secs = raceSecs;
function clock(t) {
  const s = Math.max(0, Math.floor(t));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

export function createView(ctx) {
  const canvas = h('canvas', { class: 'jp-canvas', 'aria-label': 'Hüpf-Rennen' });
  const meMark = h('span', { class: 'jp-mark me' });
  const opMark = h('span', { class: 'jp-mark op', hidden: true });
  const track = h('div', { class: 'jp-track' });
  for (let k = 1; k < E.SECTIONS; k++) track.append(h('i', { class: 'jp-flag', style: { left: `${(k / E.SECTIONS) * 100}%` } }));
  track.append(h('b', { class: 'jp-goal' }, '🏁'), opMark, meMark);
  const bar = h('div', { class: 'jp-bar' }, track);
  const root = h('div', { class: 'jp' }, bar, canvas);
  ctx.area.append(root);
  // Solange das Rennen offen ist, darf die Seite nicht verrutschen (kein Wischen, kein Mitziehen)
  document.documentElement.classList.add('jp-lock');
  window.scrollTo(0, 0);
  const g = canvas.getContext('2d');
  const statusEl = h('span', {}, 'Gleich geht’s los …');

  let tr = null;            // Strecke
  let rn = null;            // meine Figur
  let seed = null;
  let raceT0 = null;        // performance.now() beim Start (Rennzeit 0)
  let lastFrame = null;
  let acc = 0;
  let wraps = 0;   // wie oft über den Rand (je Rennen)
  let raf = null;
  let ended = false;
  let destroyed = false;
  let readySent = false;
  let myMs = null;          // meine Zielzeit (ms)
  let finSent = false;
  let finBusy = false;
  let finLast = 0;
  let lastPosSent = -1;
  let lastHeightSent = -1;
  let lastPoll = 0;
  let behind = 0;           // Sekunden deutlich hinten (für den Booster)
  let size = { w: 0, h: 0, k: 1, dpr: 1 };
  const msgs = [];          // { text, until, lines }
  const log = [];           // alle Meldungen (nur für Tests)
  const seenHits = new Set();
  const springAt = new Map(); // Plattform-ID -> Zeitpunkt (Feder-Animation)
  const opened = [];        // aufspringende Schatztruhen { it, t }
  const crumbs = [];        // Bruchstücke zerbrochener Plattformen
  let blots = [];           // Tintenkleckse
  const opp = { snaps: [], h: 0, fin: false, lastMsg: -1e9, frozen: false };
  let bottleTaken = false;  // Bierflasche schon weg (einer hat sie)
  let bottleBusy = false;
  let darkCv = null;        // „Licht aus“: Ebene mit dem Lichtkreis
  const keys = { left: false, right: false };
  const pointers = new Map();
  let autoOn = AUTO;

  const meN = () => (ctx.match.p1 === ctx.me.id ? 1 : 2);
  const oppN = () => 3 - meN();
  const oppName = () => (ctx.opponent && ctx.opponent.name) || 'Gegner';
  const st = () => (ctx.match && ctx.match.state) || {};

  // Meldung oben im Bild. icon 'flag': die Sansibar-Fahne (wie an der Strecke) vor dem Text
  function say(text, sec = 2.2, icon = null) {
    msgs.push({ text, until: performance.now() + sec * 1000, lines: null, icon });
    while (msgs.length > 3) msgs.shift();
    if (AUTO) log.push(icon === 'flag' ? `[Fahne] ${text}` : text);
  }

  // ---------- Funk-Kanal zum Gegner ----------
  let chan = null;
  let chanOk = false;
  function openChannel(matchId) {
    chan = sb.channel('jump-' + matchId, { config: { broadcast: { self: false } } });
    chan.on('broadcast', { event: 'pos' }, ({ payload }) => onPos(payload))
      .on('broadcast', { event: 'hit' }, ({ payload }) => payload && onHit(payload.from, payload.id, payload.k, null, !!payload.self))
      .on('broadcast', { event: 'ack' }, ({ payload }) => {
        if (payload && payload.to === meN() && payload.blocked && !ended) say(`🛡️ ${oppName()} hatte ein Schild – abgewehrt.`);
      })
      .on('broadcast', { event: 'fin' }, ({ payload }) => { if (payload && payload.n === oppN()) onOppFinish(); })
      .subscribe((status) => { chanOk = status === 'SUBSCRIBED'; });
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

  function onPos(p) {
    if (!p || p.n !== oppN() || typeof p.x !== 'number' || typeof p.y !== 'number') return;
    const now = performance.now();
    opp.snaps.push({ at: now, x: p.x, y: p.y });
    while (opp.snaps.length > 6) opp.snaps.shift();
    opp.h = p.y;
    opp.frozen = !!p.fz;
    opp.lastMsg = now;
  }

  function onOppFinish() {
    if (opp.fin) return;
    opp.fin = true;
    if (!ended && myMs == null) say(`🏁 ${oppName()} ist im Ziel!`, 3);
  }

  // Störaktion (live oder über den Server; jede zählt nur einmal). from: wer die Truhe geöffnet hat.
  // self = Eigentor: trifft den, der sie geöffnet hat – mich selbst (from = ich) oder den Gegner (dann nur eine Meldung).
  function onHit(from, id, kind, at, self = false) {
    if (!KIND[kind] || E.SELF_KINDS.includes(kind)) return;
    if (from !== oppN() && !(self && from === meN())) return;
    const key = `${from}:${self ? 's' : 'h'}:${id}`;
    if (seenHits.has(key)) return;
    seenHits.add(key);
    if (!rn || rn.done || ended) return;
    if (at != null && ctx.serverNow() - at > 15000) return; // uralt (z. B. war ich lange weg)
    if (self && from === oppN()) { say(`😂 Eigentor! ${oppName()} hat ${KIND[kind].name} selbst abbekommen.`, 2.6); return; }
    const t = Math.max(0, raceTime() ?? 0);
    if (E.hit(rn, kind, t) === 'blocked') {
      if (self) say('🛡️ Eigentor – aber dein Schild hat es abgewehrt!', 2.6);
      else {
        say(`🛡️ Dein Schild hat ${KIND[kind].name} von ${oppName()} abgewehrt!`, 2.6);
        send('ack', { to: oppN(), id, blocked: true });
      }
      return;
    }
    say(self ? `🙈 Eigentor! ${KIND[kind].self}` : KIND[kind].got(oppName()), 2.6);
    if (kind === 'ink') makeBlots();
    if (navigator.vibrate) navigator.vibrate(50);
  }

  function makeBlots() {
    blots = [];
    const n = 6 + Math.floor(Math.random() * 3);
    for (let i = 0; i < n; i++) {
      const b = { x: 14 + Math.random() * 72, y: 28 + Math.random() * 100, r: 9 + Math.random() * 12, drops: [] };
      for (let j = 0; j < 5; j++) {
        const a = Math.random() * Math.PI * 2, d = b.r * (0.9 + Math.random() * 0.7);
        b.drops.push({ x: b.x + Math.cos(a) * d, y: b.y + Math.sin(a) * d, r: 1.5 + Math.random() * 3 });
      }
      blots.push(b);
    }
  }

  // ---------- Zeit ----------
  // Rennzeit in Sekunden (vor dem Start negativ), null solange es noch nicht losgeht
  function raceTime(now = performance.now()) {
    const s = st();
    if (s.phase !== 'race') return null;
    if (raceT0 == null) {
      const start = ts(s.start);
      if (Number.isNaN(start)) return null;
      const until = start - ctx.serverNow();
      if (until > 0) return -until / 1000;
      raceT0 = now + until; // ab jetzt läuft die Uhr auf dem Handy weiter
    }
    return (now - raceT0) / 1000;
  }

  // ---------- Steuerung: linke oder rechte Hälfte gedrückt halten (oder Pfeiltasten) ----------
  function inputDir() {
    let l = keys.left, r = keys.right;
    for (const side of pointers.values()) { if (side < 0) l = true; else r = true; }
    return l === r ? 0 : l ? -1 : 1;
  }
  function sideOf(e) {
    const rect = canvas.getBoundingClientRect();
    return e.clientX < rect.left + rect.width / 2 ? -1 : 1;
  }
  const onDown = (e) => {
    pointers.set(e.pointerId, sideOf(e));
    try { root.setPointerCapture(e.pointerId); } catch { /* egal */ }
    e.preventDefault();
  };
  const onMove = (e) => { if (pointers.has(e.pointerId)) pointers.set(e.pointerId, sideOf(e)); };
  const onUp = (e) => { pointers.delete(e.pointerId); };
  root.addEventListener('pointerdown', onDown);
  root.addEventListener('pointermove', onMove);
  root.addEventListener('pointerup', onUp);
  root.addEventListener('pointercancel', onUp);
  // nur wenn das Spielfeld selbst den Finger verliert (nicht ein Kind-Element beim Übergeben)
  root.addEventListener('lostpointercapture', (e) => { if (e.target === root) onUp(e); });
  root.addEventListener('contextmenu', (e) => e.preventDefault());
  const onKey = (down) => (e) => {
    if (e.key === 'ArrowLeft') keys.left = down;
    else if (e.key === 'ArrowRight') keys.right = down;
    else return;
    e.preventDefault();
  };
  const keyDown = onKey(true), keyUp = onKey(false);
  const release = () => { keys.left = keys.right = false; pointers.clear(); };
  const onVisible = () => { if (document.hidden) release(); };
  window.addEventListener('keydown', keyDown);
  window.addEventListener('keyup', keyUp);
  window.addEventListener('blur', release);
  document.addEventListener('visibilitychange', onVisible);

  // ---------- Größe: auf jedem Handy derselbe Ausschnitt (100 × 160), so groß wie möglich ----------
  // Läuft in jedem Bild: wird oben etwas höher (Namen, zweizeiliger Hinweis, „Gegner ist weg“),
  // wird das Spielfeld sofort kleiner, damit die Seite nie höher als der Bildschirm ist.
  function fit() {
    const scr = root.closest('.screen');
    const foot = scr && scr.querySelector('.match-foot');
    const pad = scr ? parseFloat(getComputedStyle(scr).paddingBottom) || 0 : 24;
    const below = (foot ? foot.offsetHeight : 34) + 10 + pad + 2;
    const top = canvas.getBoundingClientRect().top + (window.scrollY || 0);
    const availW = root.clientWidth || 300;
    const availH = Math.max(120, window.innerHeight - top - below);
    const w = Math.floor(Math.min(availW, (availH * E.W) / E.VIEW_H));
    const hgt = Math.floor((w * E.VIEW_H) / E.W);
    const dpr = Math.min(3, window.devicePixelRatio || 1);
    if (w === size.w && hgt === size.h && dpr === size.dpr) return;
    size = { w, h: hgt, k: w / E.W, dpr };
    canvas.style.width = w + 'px';
    canvas.style.height = hgt + 'px';
    canvas.width = Math.round(w * dpr);
    canvas.height = Math.round(hgt * dpr);
    bar.style.width = w + 'px';
    for (const m of msgs) m.lines = null;
  }
  window.addEventListener('resize', fit);

  // ---------- Spiel-Schleife ----------
  function frame(now) {
    if (destroyed) return;
    raf = requestAnimationFrame(frame);
    if (!tr) return;
    const t = raceTime(now);
    if (t != null && t >= 0 && !ended && !rn.done) {
      let dt = lastFrame == null ? 0 : (now - lastFrame) / 1000;
      if (dt > 0.1) dt = 0.1; // war die App kurz weg, ist die Figur stehen geblieben
      acc += dt;
      let simT = t - acc;
      while (acc >= STEP) {
        acc -= STEP;
        simT += STEP;
        const dir = autoOn ? E.autopilot(rn, tr, simT) : inputDir();
        const x0 = rn.x;
        for (const e of E.step(rn, tr, STEP, simT, dir)) onEvent(e, simT);
        // über den Rand auf die andere Seite gelaufen (Geheimnis, siehe eggs.js)
        if (Math.abs(rn.x - x0) > E.W / 2 && ++wraps === WRAPS) foundEgg('world', { say: (text) => say(text, 3.2) });
        if (rn.done) break;
      }
      updateBooster(dt);
      if (t - lastPosSent >= SEND_POS) {
        lastPosSent = t;
        send('pos', { n: meN(), x: Math.round(rn.x * 10) / 10, y: Math.round(rn.y * 10) / 10, fz: t < rn.until.freeze ? 1 : 0 });
      }
      if (t - lastHeightSent >= SEND_HEIGHT) {
        lastHeightSent = t;
        ctx.rpc('jump_progress', { p_height: Math.round(rn.y) }).catch(() => {});
      }
    }
    lastFrame = now;
    fit();
    // hat doch etwas die Seite verschoben: sofort zurück nach oben
    if (window.scrollY || window.scrollX) window.scrollTo(0, 0);
    draw(t, now);
    updateBar();
  }

  function onEvent(e, t) {
    if (e.e === 'spring') springAt.set(e.p.id, t);
    else if (e.e === 'break') {
      const p = e.p;
      for (let i = 0; i < 4; i++) crumbs.push({ x: E.wrap(p.x + (i - 1.5) * (p.w / 4)), y: p.y, vy: 10 + i * 6, t0: t });
    } else if (e.e === 'trap') {
      const p = e.p;
      for (let i = 0; i < 5; i++) crumbs.push({ x: E.wrap(E.platX(p, t) + (i - 2) * (p.w / 5)), y: p.y, vy: 6 + i * 5, t0: t });
      say(TRAP_TEXT[e.why] || TRAP_TEXT.crumble, 1.8);
      if (navigator.vibrate) navigator.vibrate(40);
    } else if (e.e === 'station') say(`Fahne ${e.k} von ${E.SECTIONS - 1}`, 1.6, 'flag');
    else if (e.e === 'fall') {
      say(e.k ? `Runtergefallen – weiter an Fahne ${e.k}` : 'Runtergefallen – zurück zum Start', 2);
      saveFalls();
    } else if (e.e === 'item') {
      const it = e.it;
      opened.push({ it, t });
      // Eigentor: etwa jede 5. Störaktion trifft einen selbst (Schild und Jetpack nie)
      const attack = !E.SELF_KINDS.includes(it.k);
      const own = attack && Math.random() < ownGoalChance();
      if (ctx.practice) {
        if (own) onHit(meN(), it.id, it.k, null, true);
        else say(KIND[it.k].practice, 2.4);
        return;
      }
      if (own) {
        onHit(meN(), it.id, it.k, null, true);
        send('hit', { from: meN(), id: it.id, k: it.k, self: true });
      } else {
        say(KIND[it.k].sent(oppName()), 2.2);
        if (attack) send('hit', { from: meN(), id: it.id, k: it.k });
      }
      sendItem(it, 0, own);
    } else if (e.e === 'bottle') {
      if (!bottleTaken && !ctx.practice) claimBottle(0);
    } else if (e.e === 'finish') {
      myMs = Math.round(t * 1000);
      say(`🏁 Im Ziel! ${secs(myMs)}`, 60);
      send('pos', { n: meN(), x: rn.x, y: tr.goal, fz: 0 });
      send('fin', { n: meN() });
      sendFinish();
    }
  }

  function sendItem(it, tries, own) {
    ctx.rpc('jump_item', { p_item: it.id, p_kind: it.k, p_self: !!own }).catch(() => {
      if (tries < 3 && !ended) setTimeout(() => sendItem(it, tries + 1, own), 1200);
    });
  }

  // Bierflasche berührt: der Server entscheidet, wer zuerst da war (das Pop-up kommt dann aus match.js)
  async function claimBottle(tries) {
    if (bottleBusy || ended) return;
    bottleBusy = true;
    try {
      const res = await ctx.rpc('jump_bottle');
      if (res) ctx.apply(res.match, res.now);
    } catch (err) {
      if (tries < 3 && !/unknown_match|not_logged_in/.test(String(err && err.message))) {
        setTimeout(() => claimBottle(tries + 1), 1000);
      }
    } finally {
      bottleBusy = false;
    }
  }

  // Wie oft runtergefallen (für „Ohne Absturz“) – auch über ein Neuladen hinweg
  const fallsKey = () => `jp:falls:${ctx.match.id}`;
  function saveFalls() {
    if (ctx.practice) return;
    try { sessionStorage.setItem(fallsKey(), String(rn.falls)); } catch { /* egal */ }
  }

  // Zielzeit an den Server (bei einem Funkloch immer wieder, bis es klappt)
  async function sendFinish() {
    if (finSent || finBusy || ended || myMs == null) return;
    finBusy = true;
    finLast = Date.now();
    try {
      const res = await ctx.rpc('jump_finish', { p_ms: myMs, p_falls: rn.falls });
      finSent = true;
      if (res) ctx.apply(res.match, res.now);
    } catch (err) {
      if (/too_early|unknown_match|not_logged_in/.test(String(err && err.message))) finSent = true;
    } finally {
      finBusy = false;
    }
  }

  // Booster: wer deutlich hinten liegt (mehr als ein Abschnitt zwischen zwei Fahnen),
  // bekommt alle 10 Sekunden drei höhere und schnellere Sprünge
  function updateBooster(dt) {
    const oh = oppHeight();
    if (oh != null && oh - rn.y > tr.goal / E.SECTIONS) {
      behind += dt;
      if (behind >= E.BOOST_EVERY) {
        behind = 0;
        rn.boost = E.BOOST_JUMPS;
        say('⚡ Booster! Die nächsten 3 Sprünge gehen höher.', 2.4);
      }
    } else behind = 0;
  }

  function oppHeight() {
    if (opp.fin) return tr.goal;
    if (performance.now() - opp.lastMsg < 2500) return opp.h;
    const v = Number(st()['h' + oppN()]);
    return Number.isFinite(v) ? v : null;
  }

  // Position des Gegners leicht verzögert und weich zwischen seinen letzten Meldungen
  function ghost(now) {
    const sn = opp.snaps;
    if (!sn.length || now - opp.lastMsg > 4000) return null;
    const at = now - 150;
    let a = sn[0], b = sn[sn.length - 1];
    if (at >= b.at) return { x: b.x, y: b.y };
    if (at <= a.at) return { x: a.x, y: a.y };
    for (let i = 0; i < sn.length - 1; i++) if (sn[i].at <= at && sn[i + 1].at >= at) { a = sn[i]; b = sn[i + 1]; break; }
    const f = Math.max(0, Math.min(1, (at - a.at) / (b.at - a.at || 1)));
    return { x: E.wrap(a.x + E.wdist(a.x, b.x) * f), y: a.y + (b.y - a.y) * f };
  }

  // ---------- Zeichnen ----------
  function draw(t, now) {
    const { w, h: H, k, dpr } = size;
    if (!w) return;
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.fillStyle = PAPER;
    g.fillRect(0, 0, w, H);
    const cam = rn.cam;
    const sx = (x) => x * k;
    const sy = (y) => H - (y - cam) * k;
    const tt = t == null ? 0 : Math.max(0, t);
    const visible = (y) => y > cam - 20 && y < cam + E.VIEW_H + 30;
    // rechts raus = links wieder rein: am Rand auf beiden Seiten zeichnen
    const wrapDraw = (x, half, fn) => {
      fn(x);
      if (x - half < 0) fn(x + E.W);
      if (x + half > E.W) fn(x - E.W);
    };

    // Ziel: Schachbrett-Band, „ZIEL“ und die Säbel
    if (visible(tr.goal)) {
      const y = sy(tr.goal);
      const n = 20, cw = w / n, ch = 3 * k;
      for (let i = 0; i < n; i++) for (let j = 0; j < 2; j++) {
        g.fillStyle = (i + j) % 2 ? INK : '#fff';
        g.fillRect(i * cw, y - (j + 1) * ch, cw + 0.5, ch);
      }
      const img = sabresImage(INK), sw = 20 * k, sh = sw * SABRES_RATIO;
      if (img) g.drawImage(img, w / 2 - sw / 2, y - 9 * k - sh, sw, sh);
      g.fillStyle = INK;
      g.font = `900 ${5 * k}px ${TEXT_FONT}`;
      g.textAlign = 'center';
      g.textBaseline = 'alphabetic';
      g.fillText('ZIEL', w / 2, y - 11 * k - sh);
    }

    // Plattformen
    const plats = tr.plats;
    for (let i = E.firstAtOrAbove(plats, cam - 20); i < plats.length && plats[i].y < cam + E.VIEW_H + 20; i++) {
      const p = plats[i];
      if (p.t === 's') { drawStation(p, sy(p.y), w, k); continue; }
      if (rn.broken.has(p.id)) continue;
      const back = rn.gone.get(p.id);
      if (back != null && back > tt) {
        // weggebrochen (Falle): ganz blass, kurz vor dem Nachwachsen wird sie wieder kräftig
        const left = back - tt;
        g.globalAlpha = left < 0.6 ? 0.15 + 0.85 * (1 - left / 0.6) : 0.12;
        wrapDraw(E.platX(p, tt), p.w / 2 + 3, (x) => drawPlat(p, sx(x), sy(p.y), k, tt));
        g.globalAlpha = 1;
        continue;
      }
      wrapDraw(E.platX(p, tt), p.w / 2 + 3, (x) => drawPlat(p, sx(x), sy(p.y), k, tt));
    }
    // Bruchstücke
    for (let i = crumbs.length - 1; i >= 0; i--) {
      const c = crumbs[i], age = tt - c.t0;
      if (age > 0.6 || age < 0) { crumbs.splice(i, 1); continue; }
      g.fillStyle = INK;
      g.globalAlpha = 1 - age / 0.6;
      g.fillRect(sx(c.x) - 1.6 * k, sy(c.y - c.vy * age - 60 * age * age) - 0.8 * k, 3.2 * k, 1.6 * k);
      g.globalAlpha = 1;
    }
    // Schatztruhen: schweben leicht und leuchten golden
    const at = now / 1000;
    for (const it of tr.items) {
      if (rn.got.has(it.id) || !visible(it.y)) continue;
      const Y = sy(it.y + Math.sin(at * 2.2 + it.id) * 1.1);
      wrapDraw(it.x, 9, (x) => drawChest(sx(x), Y, k, at + it.id * 0.7, 0));
    }
    // Bierflasche: schwebt und leuchtet, bis einer sie hat
    const bt = tr.bottle;
    if (bt && !bottleTaken && !rn.bottle && visible(bt.y)) {
      const Y = sy(bt.y + Math.sin(at * 2.6) * 1.2), bh = 10 * k, bw = bh / BEER_RATIO;
      wrapDraw(bt.x, 6, (x) => drawBottle(sx(x), Y, bw, bh, k, at));
    }
    // … und springen auf, wenn man reinspringt: das Symbol fliegt heraus
    for (let i = opened.length - 1; i >= 0; i--) {
      const o = opened[i], age = tt - o.t;
      if (age > OPEN_TIME || age < -0.05) { opened.splice(i, 1); continue; }
      if (!visible(o.it.y)) continue;
      const Y = sy(o.it.y);
      wrapDraw(o.it.x, 9, (x) => drawChest(sx(x), Y, k, at, Math.max(0, age), KIND[o.it.k].icon));
    }

    // Gegner (halb durchsichtig) – oder ein Pfeil am Rand, wenn er gerade nicht im Bild ist
    const gp = ended ? null : ghost(now);
    const oppEmoji = (ctx.opponent && ctx.opponent.emoji) || '❔';
    if (gp) {
      if (gp.y > cam + E.VIEW_H - 4) edgeMark(oppEmoji, sx(gp.x), 7 * k, '▲', k);
      else if (gp.y < cam - 2) edgeMark(oppEmoji, sx(gp.x), H - 7 * k, '▼', k);
      else {
        g.globalAlpha = 0.38;
        wrapDraw(gp.x, E.FIG / 2, (x) => {
          if (opp.frozen) iceBox(sx(x), sy(gp.y), k);
          emoji(oppEmoji, sx(x), sy(gp.y), E.FIG * k);
        });
        g.globalAlpha = 1;
      }
    }

    // ich (blinkt kurz nach dem Runterfallen)
    const blink = active('respawn', t) && Math.floor(now / 100) % 2 === 0;
    if (!blink) {
      wrapDraw(rn.x, E.FIG / 2 + 3, (x) => {
        const X = sx(x), Y = sy(rn.y);
        if (active('freeze', t)) iceBox(X, Y, k);
        if (rn.shield) {
          g.beginPath();
          g.arc(X, Y - (E.FIG * k) / 2, 8.4 * k, 0, Math.PI * 2);
          g.lineWidth = 0.8 * k;
          g.setLineDash([2 * k, 1.4 * k]);
          g.strokeStyle = INK;
          g.stroke();
          g.setLineDash([]);
        }
        if (active('jet', t)) jetFlame(X, Y, k, now);
        emoji(ctx.me.emoji || '🙂', X, Y, E.FIG * k);
        if (rn.boost > 0) {
          g.font = `${4.5 * k}px ${EMOJI_FONT}`;
          g.textAlign = 'center';
          g.textBaseline = 'top';
          g.fillText('🔥', X, Y);
        }
      });
    }

    // Tinte
    if (active('ink', t) && blots.length) {
      g.globalAlpha = Math.min(1, (rn.until.ink - t) / 0.6) * 0.96;
      g.fillStyle = INK;
      const by = (y) => H - (y / E.VIEW_H) * H;
      for (const b of blots) {
        g.beginPath(); g.arc(sx(b.x), by(b.y), b.r * k, 0, Math.PI * 2); g.fill();
        for (const d of b.drops) { g.beginPath(); g.arc(sx(d.x), by(d.y), d.r * k, 0, Math.PI * 2); g.fill(); }
      }
      g.globalAlpha = 1;
    }
    if (active('wind', t)) drawWind(t, now, w, H, k);
    if (active('dark', t)) drawDark(t, w, H, k, cam);

    drawHud(t, now, w, H, k);
  }

  // Bierflasche mit goldenem Leuchten (ohne Bild – falls es noch lädt – ein Bier-Emoji)
  function drawBottle(X, Y, bw, bh, k, at) {
    const R = 9 * k, pulse = 0.75 + 0.25 * Math.sin(at * 3.1);
    const gr = g.createRadialGradient(X, Y, 0, X, Y, R);
    gr.addColorStop(0, `rgba(255, 214, 90, ${0.75 * pulse})`);
    gr.addColorStop(0.6, `rgba(255, 190, 40, ${0.25 * pulse})`);
    gr.addColorStop(1, 'rgba(255, 190, 40, 0)');
    g.fillStyle = gr;
    g.beginPath(); g.arc(X, Y, R, 0, Math.PI * 2); g.fill();
    const img = beerImage();
    if (img) g.drawImage(img, X - bw / 2, Y - bh / 2, bw, bh);
    else {
      g.font = `${bh}px ${EMOJI_FONT}`;
      g.textAlign = 'center';
      g.textBaseline = 'middle';
      g.fillText('🍺', X, Y);
    }
  }

  // Mini-Jetpack: flackernde Flamme unter den Füßen
  function jetFlame(X, Y, k, now) {
    const f = 1 + 0.35 * Math.sin(now / 35) + 0.2 * Math.sin(now / 13);
    g.fillStyle = 'rgba(255, 120, 20, 0.9)';
    g.beginPath(); g.moveTo(X - 2.6 * k, Y - 0.5 * k); g.quadraticCurveTo(X, Y + 8 * f * k, X + 2.6 * k, Y - 0.5 * k); g.fill();
    g.fillStyle = 'rgba(255, 220, 90, 0.95)';
    g.beginPath(); g.moveTo(X - 1.4 * k, Y - 0.5 * k); g.quadraticCurveTo(X, Y + 4.5 * f * k, X + 1.4 * k, Y - 0.5 * k); g.fill();
  }

  // Windstoß: Windlinien ziehen über das Bild
  function drawWind(t, now, w, H, k) {
    const left = rn.until.wind - t;
    const a = Math.max(0, Math.min(1, left / 0.4, (E.DURATION.wind - left) / 0.3));
    const dir = rn.windDir, T = now / 1000;
    g.save();
    g.globalAlpha = 0.5 * a;
    g.strokeStyle = INK;
    g.lineWidth = 0.6 * k;
    g.lineCap = 'round';
    for (let i = 0; i < 16; i++) {
      const sp = 70 + ((i * 37) % 50), len = 10 + ((i * 13) % 14);
      const yy = ((i * 53) % 150) + 5 + Math.sin(T * 2 + i) * 2;
      let x = ((T * sp + i * 29) % (E.W + len)) - len;
      if (dir < 0) x = E.W - x;
      const X = x * k, Y = H - yy * k;
      g.beginPath();
      g.moveTo(X, Y);
      g.quadraticCurveTo(X - dir * len * 0.5 * k, Y - 1.6 * k, X - dir * len * k, Y);
      g.stroke();
    }
    g.restore();
  }

  // Licht aus: alles komplett schwarz bis auf einen Lichtkreis um die eigene Figur
  // (Durchmesser etwa 2/3 der Breite, weicher Rand). Uhr und Meldungen kommen danach und bleiben sichtbar.
  const DARK_R = 33;
  function drawDark(t, w, H, k, cam) {
    const left = rn.until.dark - t;
    const a = Math.max(0, Math.min(1, left / 0.4, (E.DURATION.dark - left) / 0.25));
    if (!darkCv) darkCv = document.createElement('canvas');
    if (darkCv.width !== canvas.width || darkCv.height !== canvas.height) {
      darkCv.width = canvas.width;
      darkCv.height = canvas.height;
    }
    const d = darkCv.getContext('2d');
    d.setTransform(size.dpr, 0, 0, size.dpr, 0, 0);
    d.globalCompositeOperation = 'source-over';
    d.clearRect(0, 0, w, H);
    d.fillStyle = `rgba(0, 0, 0, ${a})`;
    d.fillRect(0, 0, w, H);
    d.globalCompositeOperation = 'destination-out';
    const X = rn.x * k, Y = H - (rn.y + E.FIG / 2 - cam) * k, R = DARK_R * k;
    for (const dx of [0, -w, w]) {
      const gr = d.createRadialGradient(X + dx, Y, R * 0.72, X + dx, Y, R);
      gr.addColorStop(0, 'rgba(0, 0, 0, 1)');
      gr.addColorStop(1, 'rgba(0, 0, 0, 0)');
      d.fillStyle = gr;
      d.beginPath(); d.arc(X + dx, Y, R, 0, Math.PI * 2); d.fill();
    }
    g.drawImage(darkCv, 0, 0, w, H);
  }

  // Schatztruhe (schwarz wie Tinte, mit goldenem Leuchten). open > 0: springt gerade auf (Sekunden)
  function drawChest(X, Y, k, glowT, open, icon) {
    const p = open ? Math.min(1, open / OPEN_TIME) : 0;
    const fade = open ? Math.max(0, 1 - Math.max(0, p - 0.55) / 0.45) : 1;
    const pulse = open ? 1 + p : 0.78 + 0.22 * Math.sin(glowT * 3.4);
    // Leuchten
    const R = (open ? 9 + 9 * p : 8.5) * k;
    const gr = g.createRadialGradient(X, Y, 0, X, Y, R);
    gr.addColorStop(0, `rgba(255, 214, 90, ${Math.min(1, 0.8 * pulse) * fade})`);
    gr.addColorStop(0.55, `rgba(255, 190, 40, ${0.28 * pulse * fade})`);
    gr.addColorStop(1, 'rgba(255, 190, 40, 0)');
    g.fillStyle = gr;
    g.beginPath(); g.arc(X, Y, R, 0, Math.PI * 2); g.fill();
    g.globalAlpha = fade;
    // Kiste
    const w = 9 * k, bh = 5 * k, top = Y - 1.2 * k;
    g.fillStyle = INK;
    roundRect(X - w / 2, top, w, bh, 0.9 * k);
    g.fill();
    g.fillStyle = GOLD;
    g.fillRect(X - w / 2, top + bh * 0.42, w, 0.6 * k);
    roundRect(X - 0.9 * k, top + 0.5 * k, 1.8 * k, 2.2 * k, 0.4 * k);
    g.fill();
    // Deckel (gewölbt) – beim Öffnen klappt er nach hinten auf
    g.save();
    const hx = X - w / 2 - 0.3 * k;
    g.translate(hx, top);
    if (open) g.rotate(-Math.min(1, open / 0.18) * 1.95);
    const lw = w + 0.6 * k;
    g.fillStyle = INK;
    g.beginPath();
    g.moveTo(0, 0);
    g.quadraticCurveTo(0, -3.2 * k, lw / 2, -3.2 * k);
    g.quadraticCurveTo(lw, -3.2 * k, lw, 0);
    g.closePath();
    g.fill();
    g.fillStyle = GOLD;
    g.fillRect(0, -0.7 * k, lw, 0.7 * k);
    g.restore();
    g.globalAlpha = 1;
    if (!open) return;
    // Funken
    g.fillStyle = GOLD;
    for (let i = 0; i < 6; i++) {
      const a = (i / 6) * Math.PI * 2 + 0.4, d = (3 + 9 * p) * k;
      g.globalAlpha = Math.max(0, 1 - p * 1.2);
      g.beginPath(); g.arc(X + Math.cos(a) * d, top - 2 * k + Math.sin(a) * d * 0.7, 0.7 * k, 0, Math.PI * 2); g.fill();
    }
    // Symbol fliegt heraus
    const ease = 1 - (1 - p) * (1 - p);
    g.globalAlpha = p < 0.6 ? 1 : Math.max(0, 1 - (p - 0.6) / 0.4);
    g.font = `${(4 + 4.5 * ease) * k}px ${EMOJI_FONT}`;
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    g.fillText(icon || '✨', X, top - 3 * k - ease * 13 * k);
    g.globalAlpha = 1;
  }

  // Läuft gerade eine Wirkung (Einfrieren, Tinte …)? Vor dem Start nie.
  function active(kind, t) {
    return t != null && t >= 0 && t < rn.until[kind];
  }

  function iceBox(X, Y, k) {
    g.fillStyle = 'rgba(165, 216, 255, 0.75)';
    roundRect(X - 7.5 * k, Y - 13.5 * k, 15 * k, 14.5 * k, 3 * k);
    g.fill();
  }

  function drawStation(p, y, w, k) {
    g.strokeStyle = INK;
    g.lineWidth = 1.1 * k;
    g.beginPath(); g.moveTo(0, y); g.lineTo(w, y); g.stroke();
    g.lineWidth = 0.5 * k;
    g.beginPath(); g.moveTo(0, y + 1.6 * k); g.lineTo(w, y + 1.6 * k); g.stroke();
    g.fillStyle = INK;
    if (!p.k) {
      g.font = `800 ${4 * k}px ${TEXT_FONT}`;
      g.textAlign = 'left';
      g.textBaseline = 'top';
      g.fillText('START', 3 * k, y + 3 * k);
      return;
    }
    // Sansibar-Fahne (Mast rechts, weht nach links), darunter die Nummer
    const fx = w - 9 * k, img = raceFlagImage(), s = 16 * k;
    if (img) g.drawImage(img, fx - 0.86 * s, y - 0.98 * s, s, s);
    else {
      g.lineWidth = 0.8 * k;
      g.beginPath(); g.moveTo(fx, y); g.lineTo(fx, y - 15 * k); g.stroke();
      g.beginPath(); g.moveTo(fx, y - 15 * k); g.lineTo(fx - 9 * k, y - 11.5 * k); g.lineTo(fx, y - 8 * k); g.closePath(); g.fill();
    }
    g.font = `900 ${3.4 * k}px ${TEXT_FONT}`;
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    g.fillText(String(p.k), fx - 0.43 * s, y - 2.3 * k);
  }

  function drawPlat(p, X, Y, k, tt) {
    const half = (p.w / 2) * k, th = 2.3 * k;
    g.fillStyle = INK;
    g.strokeStyle = INK;
    if (p.t === 'b') {
      // brüchig: in Stücken
      const parts = 4, gap = 1.2 * k, len = (2 * half - gap * (parts - 1)) / parts;
      for (let i = 0; i < parts; i++) {
        roundRect(X - half + i * (len + gap), Y, len, th, th / 2);
        g.fill();
      }
    } else {
      roundRect(X - half, Y, 2 * half, th, th / 2);
      g.fill();
    }
    if (p.t === 'm') {
      // beweglich: kleine Pfeile an den Enden
      g.lineWidth = 0.6 * k;
      for (const s of [-1, 1]) {
        const ex = X + s * (half + 1.6 * k), my = Y + th / 2;
        g.beginPath(); g.moveTo(ex, my - 1.4 * k); g.lineTo(ex + s * 1.4 * k, my); g.lineTo(ex, my + 1.4 * k); g.stroke();
      }
    }
    if (E.hasSpring(rn, p)) {
      // Sprungfeder als Zickzack (gerade benutzt = ausgefahren)
      const used = springAt.has(p.id) && tt - springAt.get(p.id) < 0.25;
      const hgt = (used ? 6 : 3.4) * k, fx = X + p.spring * k, zw = 1.8 * k;
      g.lineWidth = 0.7 * k;
      g.beginPath();
      g.moveTo(fx - zw, Y);
      for (let i = 1; i <= 4; i++) g.lineTo(fx + (i % 2 ? zw : -zw), Y - (hgt * i) / 4);
      g.stroke();
      roundRect(fx - 2.6 * k, Y - hgt - 1 * k, 5.2 * k, 1.1 * k, 0.5 * k);
      g.fill();
    }
  }

  function roundRect(x, y, w, hh, r) {
    g.beginPath();
    if (g.roundRect) g.roundRect(x, y, w, hh, r);
    else g.rect(x, y, w, hh);
  }

  function emoji(e, X, Y, px) {
    const img = customEmojiImage(e, INK);
    if (img) { g.drawImage(img, X - px / 2, Y - customEmojiFoot(e) * px, px, px); return; }
    g.font = `${px}px ${EMOJI_FONT}`;
    g.textAlign = 'center';
    g.textBaseline = 'bottom';
    g.fillStyle = INK;
    g.fillText(e, X, Y + px * 0.08);
  }

  function edgeMark(e, X, Y, arrow, k) {
    g.globalAlpha = 0.6;
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    g.fillStyle = INK;
    const img = customEmojiImage(e, INK);
    if (img) g.drawImage(img, X - 3 * k, Y - 3 * k, 6 * k, 6 * k);
    else { g.font = `${6 * k}px ${EMOJI_FONT}`; g.fillText(e, X, Y); }
    g.font = `900 ${3 * k}px ${TEXT_FONT}`;
    g.fillText(arrow, X, Y + (arrow === '▲' ? -5 : 5) * k);
    g.globalAlpha = 1;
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

  function drawHud(t, now, w, H, k) {
    g.textBaseline = 'top';
    // bei „Licht aus“ ist der Hintergrund schwarz: Uhr und Symbole dann hell
    g.fillStyle = t != null && active('dark', t) ? PAPER : INK;
    // Rennuhr (die letzten 30 Sekunden als Countdown)
    if (t != null && t >= 0) {
      const late = myMs == null && t > LIMIT - 30;
      g.font = `800 ${4.6 * k}px ${TEXT_FONT}`;
      g.textAlign = 'left';
      g.fillText(late ? `noch ${clock(Math.ceil(LIMIT - t))}` : clock(myMs != null ? myMs / 1000 : t), 3 * k, 3 * k);
    }
    // eigene Effekte
    if (t != null) {
      const icons = [];
      for (const kind of ['freeze', 'ink', 'swap', 'heavy', 'wind', 'dark']) {
        if (active(kind, t)) icons.push(`${KIND[kind].icon}${Math.ceil(rn.until[kind] - t)}`);
      }
      if (active('jet', t)) icons.push('🚀');
      if (rn.trapNext) icons.push('💣');
      if (rn.shield) icons.push('🛡️');
      if (rn.boost > 0) icons.push(`⚡${rn.boost}`);
      if (icons.length) {
        g.font = `700 ${4.4 * k}px ${TEXT_FONT}`;
        g.textAlign = 'right';
        g.fillText(icons.join('  '), w - 3 * k, 3 * k);
      }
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
      g.fillStyle = 'rgba(251, 250, 246, 0.85)';
      g.fillRect(0, H * 0.3, w, H * 0.3);
      g.fillStyle = INK;
      g.textAlign = 'center';
      g.textBaseline = 'middle';
      if (big) { g.font = `900 ${26 * k}px ${TEXT_FONT}`; g.fillText(big, w / 2, H * 0.44); }
      else { g.font = `800 ${6 * k}px ${TEXT_FONT}`; g.fillText(small, w / 2, H * 0.41, w - 8 * k); }
      if (big !== 'LOS!') {
        g.font = `600 ${3.8 * k}px ${TEXT_FONT}`;
        g.fillText('Links oder rechts gedrückt halten zum Lenken', w / 2, H * 0.54, w - 6 * k);
      }
    }
    // Meldungen
    for (let i = msgs.length - 1; i >= 0; i--) if (msgs[i].until < now) msgs.splice(i, 1);
    g.font = `700 ${4.2 * k}px ${TEXT_FONT}`;
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    const lineH = 5.4 * k;
    let y = H * 0.13;
    for (const m of msgs) {
      const img = m.icon === 'flag' ? raceFlagImage() : null;
      const bs = lineH * 1.4, bw = bs * 0.92;    // Plättchen mit der Fahne
      const iw = img ? bw + 1.4 * k : 0;         // Platz dafür links vom Text
      if (!m.lines) m.lines = splitLines(m.text, w - 14 * k - iw);
      const textW = Math.max(...m.lines.map((l) => g.measureText(l).width));
      const tw = Math.min(w - 6 * k, textW + 8 * k + iw);
      const bh = m.lines.length * lineH + 3.4 * k;
      g.fillStyle = INK;
      roundRect(w / 2 - tw / 2, y, tw, bh, 2.5 * k);
      g.fill();
      g.fillStyle = '#fff';
      m.lines.forEach((l, i) => g.fillText(l, w / 2 + iw / 2, y + 1.7 * k + lineH * (i + 0.5), w - 10 * k - iw));
      if (img) {
        // helles Plättchen, damit die dunkle Fahne auf der dunklen Meldung zu sehen ist
        const bx = w / 2 + iw / 2 - Math.min(textW, w - 10 * k - iw) / 2 - iw, by = y + 1.7 * k - 0.2 * lineH;
        g.fillStyle = PAPER;
        roundRect(bx, by, bw, bs, 1.6 * k);
        g.fill();
        g.drawImage(img, bx + bs * 0.02, by + bs * 0.06, bs * 0.88, bs * 0.88);
        g.fillStyle = '#fff';
      }
      y += bh + 2 * k;
    }
  }

  // Balken über dem Spielfeld: wer wie weit ist
  function updateBar() {
    const pct = (v) => `${Math.max(0, Math.min(100, (v / tr.goal) * 100)).toFixed(1)}%`;
    const mine = pct(myMs != null ? tr.goal : rn.y);
    if (meMark.style.left !== mine) meMark.style.left = mine;
    const oh = oppHeight();
    opMark.hidden = oh == null;
    if (oh != null) {
      const theirs = pct(oh);
      if (opMark.style.left !== theirs) opMark.style.left = theirs;
    }
  }

  // Nach dem Neuladen mitten im Rennen: an der letzten erreichten Fahne weiter
  function restore(s) {
    if (!ctx.practice) { try { rn.falls = Number(sessionStorage.getItem(fallsKey())) || 0; } catch { /* egal */ } }
    const mine = s['f' + meN()];
    if (mine != null) {
      myMs = Number(mine);
      finSent = true;
      rn.done = true;
      rn.y = tr.goal;
      rn.cam = tr.goal - E.VIEW_H * 0.45;
      return;
    }
    const got = s['items' + meN()];
    if (Array.isArray(got)) for (const id of got) rn.got.add(Number(id));
    const hMe = Number(s['h' + meN()]) || 0;
    let k = 0;
    while (k < tr.stations.length && tr.stations[k] <= hMe) k++;
    if (!k) return;
    rn.station = k;
    rn.y = rn.best = tr.stations[k - 1];
    rn.vy = 0;
    rn.cam = rn.y - E.VIEW_H * 0.2;
    say(`Weiter an Fahne ${k}`, 2);
  }

  // ---------- Daten vom Server ----------
  function sync(m) {
    const s = m.state || {};
    if (s.seed != null && seed !== s.seed) {
      seed = s.seed;
      tr = E.makeTrack(Number(s.seed), Number(s.goal) || 2100, { bottle: !!(s.bottle && typeof s.bottle === 'object') });
      rn = E.newRunner();
      if (s.phase === 'race') restore(s);
      if (!chan && m.status === 'active' && !ctx.practice) openChannel(m.id);
      if (!raf) { fit(); raf = requestAnimationFrame(frame); }
    }
    const mine = ctx.me.emoji || '🙂', theirs = (ctx.opponent && ctx.opponent.emoji) || '❔';
    if (meMark.textContent !== mine) meMark.textContent = mine;
    if (opMark.textContent !== theirs) opMark.textContent = theirs;
    if (m.status === 'active' && s.phase === 'wait' && !readySent) {
      readySent = true;
      ctx.call('jump_ready').then((res) => { if (!res) setTimeout(() => { readySent = false; }, 1500); });
    }
    for (const x of Array.isArray(s.hits) ? s.hits : []) {
      if (!x) continue;
      if (x.self) onHit(x.to, x.id, x.k, ts(x.at), true);          // Eigentor (meins oder das des Gegners)
      else if (x.to === meN()) onHit(oppN(), x.id, x.k, ts(x.at));
    }
    if (s.bottle && typeof s.bottle === 'object' && s.bottle.by != null) bottleTaken = true;
    if (s['f' + oppN()] != null) onOppFinish();
    if (m.status !== 'active' && !ended) {
      ended = true;
      msgs.length = 0;
      closeChannel();
    }
  }

  function updateStatus(m) {
    const s = (m && m.state) || {};
    let text = '';
    if (m && m.status === 'active' && rn) {
      const t = raceTime();
      if (s.phase === 'wait' || t == null || t < 0) text = 'Gleich geht’s los …';
      else if (myMs != null) text = 'Im Ziel! Gleich kommt das Ergebnis …';
      else if (opp.fin) text = `${oppName()} ist im Ziel!`;
      else if (t < 4) text = 'Los! Halte links oder rechts gedrückt.';
      else {
        const oh = oppHeight();
        text = oh == null ? `Fahne ${rn.station} von ${E.SECTIONS - 1}` : rn.y >= oh ? 'Du führst!' : `${oppName()} führt`;
      }
    }
    if (statusEl.textContent !== text) statusEl.textContent = text;
  }

  let testItems = 0;
  if (AUTO) {
    // Test-Zugang (nur lokal mit Autopilot)
    window.__jump = {
      get rn() { return rn; }, get tr() { return tr; }, get myMs() { return myMs; }, get chanOk() { return chanOk; },
      get ended() { return ended; }, opp, log, raceTime: () => raceTime(), dir: () => inputDir(),
      get bottleTaken() { return bottleTaken; },
      // Bierflasche anfassen (wie beim Hinspringen)
      touchBottle() { if (!tr || !tr.bottle || rn.bottle) return false; rn.bottle = true; onEvent({ e: 'bottle' }, raceTime()); return true; },
      // Störaktion selbst auslösen: own = Eigentor
      open(kind, own) {
        const t = raceTime();
        const it = { id: 30 + (testItems++ % 20), x: rn.x, y: rn.y, k: kind };
        if (own) { onHit(meN(), it.id, kind, null, true); send('hit', { from: meN(), id: it.id, k: kind, self: true }); sendItem(it, 0, true); }
        else { say(KIND[kind].sent(oppName()), 2.2); if (!E.SELF_KINDS.includes(kind)) send('hit', { from: meN(), id: it.id, k: kind }); sendItem(it, 0, false); }
        if (kind === 'jet') rn.until.jet = t + E.JET.time;
        if (kind === 'shield') rn.shield = true;
        return true;
      },
      set auto(v) { autoOn = !!v; },
      pick(id) {
        const it = tr && tr.items[id];
        const t = raceTime();
        if (!it || rn.got.has(id) || t == null || t < 0) return false;
        rn.got.add(id);
        if (it.k === 'shield') rn.shield = true;
        onEvent({ e: 'item', it }, t);
        return true;
      },
      recv(kind) { onHit(oppN(), 1000 + seenHits.size, kind, null); },
    };
  }

  return {
    reviewable: false,
    isStale: (old, row) => (Number(row.state.seq) || 0) < (Number(old.state.seq) || 0),
    showTimer: () => false,
    resultDelay: () => 900,
    resultInfo(m) {
      const s = m.state || {};
      if (m.end_reason === 'time') return 'Nach 3 Minuten war keiner im Ziel.';
      const mine = s['f' + meN()], theirs = s['f' + oppN()];
      const parts = [];
      if (mine != null) parts.push(`Deine Zeit: ${secs(mine)}`);
      if (theirs != null) parts.push(`${oppName()}: ${secs(theirs)}`);
      if (m.is_draw && mine != null && theirs != null) parts.push('exakt gleiche Zeit!');
      return parts.join(' · ');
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
      if (m.status !== 'active' || !tr) return;
      const now = Date.now();
      const s = m.state;
      // öfter beim Server nachfragen, wenn es spannend wird oder die Live-Verbindung hakt
      const often = s.phase === 'wait' || myMs != null || opp.fin ||
        (s.phase === 'race' && performance.now() - opp.lastMsg > 2500);
      if (often && now - lastPoll > 1200) { lastPoll = now; ctx.refresh(); }
      if (myMs != null && !finSent && now - finLast > 1500) sendFinish();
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
      document.documentElement.classList.remove('jp-lock');
      if (AUTO) delete window.__jump;
    },
  };
}

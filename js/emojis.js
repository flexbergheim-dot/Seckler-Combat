// Emojis im Spiel: erscheinen groß in der Mitte – bei beiden Spielern.
// Je teurer das Emoji, desto größer (Stufe 1–4), ab 5 Bier zusätzlich mit Emoji-Regen.
// Im Hüpf-Rennen und bei „Nicklas sucht“ etwas kleiner und kürzer (compact), damit man weiter sieht, wohin man läuft.
import { h, nameTag, beerIcon } from './ui.js';
import { tierOf } from './core.js';
import { SABRE, SABRE_MIRROR_X, SABRE_GRIP, SABRES_CROSS, SABRES_BOX } from './brand.js';

const SIZE = { 1: 84, 2: 116, 3: 150, 4: 188 };   // Größe in Pixeln je Stufe
const DURATION = 2200;                              // so lange bleibt es stehen (ms)
const COMPACT = { size: 0.6, duration: 1300 };      // Hüpf-Rennen
const RAIN = { 3: 14, 4: 26 };                      // so viele Regentropfen je Stufe

let layer = null;
function getLayer() {
  if (!layer || !layer.isConnected) {
    layer = h('div', { class: 'rx-layer', 'aria-hidden': 'true' });
    document.body.append(layer);
  }
  return layer;
}

export function showReaction({ emoji, tier = 1, from = null, compact = false }) {
  if (!emoji) return;
  const L = getLayer();
  const t = Math.max(1, Math.min(4, Number(tier) || 1));
  const dur = compact ? COMPACT.duration : DURATION;
  const size = Math.round(SIZE[t] * (compact ? COMPACT.size : 1));
  // ein neues Emoji ersetzt ein noch stehendes
  L.querySelectorAll('.rx-pop').forEach((el) => el.remove());
  const pop = h('div', { class: `rx-pop t${t}` + (compact ? ' compact' : '') },
    h('div', { class: 'rx-emoji' }, emoji),
    from && !compact ? h('div', { class: 'rx-from' }, nameTag(from)) : null);
  pop.style.setProperty('--size', size + 'px');
  pop.style.setProperty('--dur', dur + 'ms');
  L.append(pop);
  setTimeout(() => pop.remove(), dur + 80);
  if (t >= 3) rain(L, emoji, t, compact);
  if (navigator.vibrate && t >= 3 && !compact) navigator.vibrate(60);
}

// Bierflasche im Spiel geschnappt: groß in der Mitte, bei beiden Spielern.
// who: wer sie hat, mine: ich habe sie (dann „Du hast …“ und Vibration), verb: 'eingesammelt' | 'getroffen'
export function showBottle({ who = null, mine = false, verb = 'eingesammelt', compact = false }) {
  const L = getLayer();
  L.querySelectorAll('.rx-pop').forEach((el) => el.remove());
  const dur = compact ? 1900 : 2800;
  const text = mine
    ? h('div', { class: 'rx-from rx-bottle-text' }, `Du hast die Bierflasche ${verb}! `, h('b', {}, '+1 Bier'))
    : h('div', { class: 'rx-from rx-bottle-text' }, who ? nameTag(who) : 'Dein Gegner', ` hat die Bierflasche ${verb}!`);
  const pop = h('div', { class: 'rx-pop rx-bottle' + (compact ? ' compact' : '') }, beerIcon('beer rx-beer', 'Bierflasche'), text);
  pop.style.setProperty('--size', (compact ? 96 : 160) + 'px');
  pop.style.setProperty('--dur', dur + 'ms');
  L.append(pop);
  setTimeout(() => pop.remove(), dur + 80);
  if (mine && navigator.vibrate) navigator.vibrate([70, 60, 110]);
}

// Nur der Regen, ohne großes Emoji (nur auf dem eigenen Handy)
export function emojiRain(emoji, tier = 4) {
  rain(getLayer(), emoji, Math.max(3, Math.min(4, Number(tier) || 4)), false);
}
// Regen aus Bierflaschen (nur auf dem eigenen Handy)
export const beerRain = () => rain(getLayer(), () => beerIcon('beer', ''), 4, false);

// emoji: Text oder eine Funktion, die für jeden Tropfen ein neues Bild baut
function rain(L, emoji, t, compact) {
  const n = Math.round(RAIN[t] * (compact ? 0.45 : 1));
  for (let i = 0; i < n; i++) {
    const d = h('span', { class: 'rx-drop' + (compact ? ' compact' : '') }, typeof emoji === 'function' ? emoji() : emoji);
    d.style.left = `${Math.random() * 96}%`;
    d.style.setProperty('--fall', `${(compact ? 0.9 : 1.5) + Math.random() * (compact ? 0.5 : 1.1)}s`);
    d.style.setProperty('--delay', `${Math.random() * (compact ? 0.35 : 0.8)}s`);
    d.style.setProperty('--spin', `${Math.round(Math.random() * 300 - 150)}deg`);
    d.style.fontSize = `${Math.round((compact ? 18 : 26) + Math.random() * (compact ? 10 : 22))}px`;
    L.append(d);
    setTimeout(() => d.remove(), 3600);
  }
}

// Doppeltipp auf die Säbel oben links: die zwei Sansibar-Säbel springen groß in die Mitte, holen aus,
// kreuzen sich mit einem Blitz (das Handy vibriert kurz) und fliegen zurück ins Logo. Nur auf dem eigenen Handy.
const CLASH = { out: 300, swing: 380, hit: 460, recoil: 640, back: 780, end: 1100 };   // Zeitpunkte in ms
const SPARKS = 9;
let clashing = false;
export function sabreClash() {
  const logoSvg = document.querySelector('.topbar .brand .logo svg');
  const r = logoSvg && logoSvg.getBoundingClientRect();
  if (clashing || !r || !r.width) return;
  clashing = true;
  const NS = 'http://www.w3.org/2000/svg';
  const [bx, by, bw, bh] = SABRES_BOX;
  const reduce = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
  // groß: fast so breit wie der Bildschirm, aber so, dass die hochgerissenen Klingen noch draufpassen
  const W = Math.min(window.innerWidth * 0.84, 430, window.innerHeight * 0.66);
  const H = W * bh / bw;
  const big = { x: (window.innerWidth - W) / 2, y: window.innerHeight * 0.5 + W * 0.18 - H / 2, s: 1 };
  // klein: genau da, wo das Logo gezeichnet ist (das SVG füllt seine Box nur in einer Richtung ganz)
  const fit = Math.min(r.width / bw, r.height / bh);
  const home = { x: r.left + (r.width - bw * fit) / 2, y: r.top + (r.height - bh * fit) / 2, s: (bw * fit) / W };
  const [gx, gy] = SABRE_GRIP;
  const [cx, cy] = SABRES_CROSS;

  const back = h('div', { class: 'clash-back' });
  const svg = document.createElementNS(NS, 'svg');
  svg.setAttribute('class', 'clash-svg');
  svg.setAttribute('viewBox', `${bx} ${by} ${bw} ${bh}`);
  svg.setAttribute('aria-hidden', 'true');
  svg.style.width = `${W}px`;
  svg.style.height = `${H}px`;
  svg.style.opacity = '0';   // erst ab dem ersten Bild sichtbar, dann schon an der richtigen Stelle
  const sparks = Array.from({ length: SPARKS }, (_, i) => (i / SPARKS) * Math.PI * 2 + Math.random() * 0.5);
  svg.innerHTML = '<defs><radialGradient id="sc-clash-glow">'
    + '<stop offset="0" stop-color="#fff"/><stop offset="0.35" stop-color="#fff6d6"/>'
    + '<stop offset="1" stop-color="#f2c94c" stop-opacity="0"/></radialGradient></defs>'
    + `<g class="clash-b"><path fill="currentColor" transform="translate(${SABRE_MIRROR_X} 0) scale(-1 1)" d="${SABRE}"/></g>`
    + `<g class="clash-a"><path fill="currentColor" d="${SABRE}"/></g>`
    + `<circle class="clash-flash" cx="${cx}" cy="${cy}" r="0" fill="url(#sc-clash-glow)" opacity="0"/>`
    + sparks.map(() => '<line class="clash-spark" stroke="#f2c94c" stroke-width="1.6" stroke-linecap="round" opacity="0"/>').join('');
  const gA = svg.querySelector('.clash-a');
  const gB = svg.querySelector('.clash-b');
  const flash = svg.querySelector('.clash-flash');
  const lines = [...svg.querySelectorAll('.clash-spark')];
  document.documentElement.classList.add('clash-on');
  document.body.append(back, svg);

  const clamp = (v) => Math.max(0, Math.min(1, v));
  const part = (t, a, b) => clamp((t - a) / (b - a));
  const outBack = (p) => 1 + 2.2 * (p - 1) ** 3 + 1.2 * (p - 1) ** 2;   // schießt kurz über das Ziel hinaus
  const outCubic = (p) => 1 - (1 - p) ** 3;
  const inCubic = (p) => p ** 3;
  const mix = (a, b, p) => a + (b - a) * p;
  const OPEN = 42;   // so weit holen die Säbel aus (Grad)

  const pose = (t) => {
    let k, ang, shake = 0, dim;
    if (reduce) {
      k = 1;
      ang = 0;
      dim = t < 200 ? t / 200 : t > 800 ? 1 - part(t, 800, 1000) : 1;
    } else if (t < CLASH.out) {
      const p = part(t, 0, CLASH.out);
      k = outBack(p);
      ang = OPEN * outCubic(p);
      dim = outCubic(p);
    } else if (t < CLASH.swing) {
      k = 1;
      ang = OPEN + 4 * Math.sin(part(t, CLASH.out, CLASH.swing) * Math.PI / 2);   // noch ein Stück weiter ausholen
      dim = 1;
    } else if (t < CLASH.hit) {
      k = 1;
      ang = (OPEN + 4) * (1 - inCubic(part(t, CLASH.swing, CLASH.hit)));
      dim = 1;
    } else if (t < CLASH.back) {
      const p = part(t, CLASH.hit, CLASH.recoil);
      k = 1 + 0.06 * Math.sin(Math.PI * Math.min(1, p * 1.6));   // Ruck beim Aufprall
      ang = -6 * Math.sin(Math.PI * p) * (1 - p);                  // federt nach dem Treffer kurz nach
      shake = t < CLASH.recoil ? 7 * (1 - p) : 0;
      dim = 1;
    } else {
      const p = part(t, CLASH.back, CLASH.end);
      k = 1 - inCubic(p);
      ang = 0;
      dim = 1 - p;
    }
    return { k, ang, shake, dim };
  };

  let hit = false;
  const t0 = performance.now();
  const total = reduce ? 1000 : CLASH.end;
  const hitAt = reduce ? 300 : CLASH.hit;
  const frame = (now) => {
    const t = now - t0;
    if (t >= total) return finish();
    const { k, ang, shake, dim } = pose(t);
    const x = reduce ? big.x : mix(home.x, big.x, k) + (Math.random() * 2 - 1) * shake;
    const y = reduce ? big.y : mix(home.y, big.y, k) + (Math.random() * 2 - 1) * shake;
    const s = reduce ? 1 : mix(home.s, big.s, k);
    svg.style.transform = `translate(${x}px, ${y}px) scale(${s})`;
    svg.style.opacity = reduce ? String(dim) : '1';
    back.style.opacity = String(dim);
    gA.setAttribute('transform', `rotate(${ang} ${gx} ${gy})`);
    gB.setAttribute('transform', `rotate(${-ang} ${SABRE_MIRROR_X - gx} ${gy})`);
    if (!hit && t >= hitAt) {
      hit = true;
      if (navigator.vibrate) { try { navigator.vibrate(60); } catch { /* egal */ } }
    }
    // Blitz und Funken am Kreuzungspunkt
    const f = hit ? part(t, hitAt, hitAt + 220) : 0;
    flash.setAttribute('r', String(hit ? 4 + 30 * outCubic(f) : 0));
    flash.setAttribute('opacity', String(hit ? 1 - f : 0));
    const sp = hit && !reduce ? part(t, hitAt, hitAt + 300) : 0;
    lines.forEach((ln, i) => {
      const a = sparks[i];
      const r1 = 5 + 34 * outCubic(sp);
      const r2 = r1 + 7 * (1 - sp);
      ln.setAttribute('x1', String(cx + Math.cos(a) * r1));
      ln.setAttribute('y1', String(cy + Math.sin(a) * r1));
      ln.setAttribute('x2', String(cx + Math.cos(a) * r2));
      ln.setAttribute('y2', String(cy + Math.sin(a) * r2));
      ln.setAttribute('opacity', String(sp > 0 && sp < 1 ? 1 - sp : 0));
    });
    raf = requestAnimationFrame(frame);
  };
  let raf = requestAnimationFrame(frame);
  // falls das Handy die Animation anhält (App im Hintergrund): trotzdem sauber aufräumen
  const safety = setTimeout(() => finish(), total + 1500);
  function finish() {
    if (!clashing) return;
    clashing = false;
    cancelAnimationFrame(raf);
    clearTimeout(safety);
    back.remove();
    svg.remove();
    document.documentElement.classList.remove('clash-on');
  }
}

// Reihe mit eigenen Emojis zum Antippen.
// selectable: eins auswählen (nochmal tippen = abwählen), sonst wird onPick sofort ausgelöst.
export function emojiRow(items, { onPick, selectable = false, selected = null, disabled = false } = {}) {
  const row = h('div', { class: 'emo-row' });
  let sel = selected;
  const draw = () => {
    row.innerHTML = '';
    for (const it of items) {
      row.append(h('button', {
        type: 'button',
        class: `emo-btn t${tierOf(it)}` + (sel === it.id ? ' sel' : ''),
        disabled,
        title: `${it.price} Bier`,
        onclick: () => {
          if (selectable) { sel = sel === it.id ? null : it.id; draw(); }
          onPick && onPick(selectable ? (sel == null ? null : it) : it);
        },
      }, it.emoji));
    }
  };
  draw();
  return row;
}

// Emoji-Knopf im Spiel („😀 3“) mit aufklappbarer Auswahl
export function emojiTray({ items, left = 3, onSend }) {
  let remaining = left;
  let busy = false;
  const count = h('span', { class: 'tray-count' });
  const btn = h('button', { class: 'btn ghost small tray-btn', type: 'button', 'aria-label': 'Emoji schicken' }, '😀 ', count);
  const panel = h('div', { class: 'tray-panel', hidden: true },
    h('div', { class: 'tray-head' }, h('span', {}, 'Emoji schicken'), h('span', { class: 'muted small tray-left' })),
    emojiRow(items, {
      onPick: async (it) => {
        if (busy || remaining <= 0) return;
        busy = true;
        close();
        try { await onSend(it); } finally { busy = false; }
      },
    }));
  const wrap = h('div', { class: 'tray' }, panel, btn);
  const update = () => {
    count.textContent = String(Math.max(0, remaining));
    btn.disabled = remaining <= 0;
    panel.querySelector('.tray-left').textContent = remaining === 1 ? 'noch 1' : `noch ${Math.max(0, remaining)}`;
  };
  const open = () => { panel.hidden = false; document.addEventListener('pointerdown', outside, true); };
  const close = () => { panel.hidden = true; document.removeEventListener('pointerdown', outside, true); };
  const outside = (e) => { if (!wrap.contains(e.target)) close(); };
  btn.addEventListener('click', () => (panel.hidden ? open() : close()));
  update();
  return {
    el: wrap,
    setLeft(n) { remaining = n; update(); if (remaining <= 0) close(); },
    get left() { return remaining; },
    close,
  };
}

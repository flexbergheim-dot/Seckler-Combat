// Emojis im Spiel: erscheinen groß in der Mitte – bei beiden Spielern.
// Je teurer das Emoji, desto größer (Stufe 1–4), ab 5 Bier zusätzlich mit Emoji-Regen.
// Im Hüpf-Rennen etwas kleiner und kürzer (compact), damit man weiter sieht, wohin man springt.
import { h, nameTag, beerIcon } from './ui.js';
import { tierOf } from './core.js';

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

function rain(L, emoji, t, compact) {
  const n = Math.round(RAIN[t] * (compact ? 0.45 : 1));
  for (let i = 0; i < n; i++) {
    const d = h('span', { class: 'rx-drop' + (compact ? ' compact' : '') }, emoji);
    d.style.left = `${Math.random() * 96}%`;
    d.style.setProperty('--fall', `${(compact ? 0.9 : 1.5) + Math.random() * (compact ? 0.5 : 1.1)}s`);
    d.style.setProperty('--delay', `${Math.random() * (compact ? 0.35 : 0.8)}s`);
    d.style.setProperty('--spin', `${Math.round(Math.random() * 300 - 150)}deg`);
    d.style.fontSize = `${Math.round((compact ? 18 : 26) + Math.random() * (compact ? 10 : 22))}px`;
    L.append(d);
    setTimeout(() => d.remove(), 3600);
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

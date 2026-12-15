// Kleine Helfer für die Oberfläche

export function h(tag, attrs = {}, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === false || v == null) continue;
    if (k === 'class') el.className = v;
    else if (k === 'style' && typeof v === 'object') Object.assign(el.style, v);
    else if (k.startsWith('on')) el.addEventListener(k.slice(2).toLowerCase(), v);
    else if (k === 'html') el.innerHTML = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  for (const c of children.flat(Infinity)) {
    if (c == null || c === false) continue;
    el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
  return el;
}

let toastTimer;
export function toast(msg, ms = 2800) {
  const t = document.getElementById('toast');
  t.textContent = msg;
  t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (t.hidden = true), ms);
}

// Modal: gibt eine Funktion zum Schließen zurück
export function modal(content, { onClose, dismissable = true } = {}) {
  const root = document.getElementById('modal-root');
  const back = h('div', { class: 'modal-back' });
  const box = h('div', { class: 'modal' }, content);
  back.append(box);
  let closed = false;
  const close = () => {
    if (closed) return;
    closed = true;
    back.remove();
    onClose && onClose();
  };
  if (dismissable) back.addEventListener('click', (e) => { if (e.target === back) close(); });
  root.append(back);
  return close;
}

export function closeAllModals() {
  document.getElementById('modal-root').innerHTML = '';
}

export function nameTag(p, { big = false } = {}) {
  if (!p) return h('span', { class: 'name' }, '?');
  return h('span', { class: 'nametag' + (big ? ' big' : '') },
    h('span', { class: 'emoji' }, p.emoji),
    h('span', { class: 'name', style: { color: p.color } }, p.name));
}

export const LOGO_SVG = `<svg viewBox="-110 -110 220 220" aria-hidden="true"><defs><g id="sab" fill="currentColor"><path d="M -5 38 C -6 -10 -2 -58 13 -98 C 9 -66 7 -26 6 38 Z"/><path d="M 1 -60 C 3 -30 3 0 2 34" stroke="#000" stroke-width="1.6" fill="none"/><rect x="-24" y="37" width="48" height="7" rx="3.5"/><rect x="-5" y="44" width="10" height="34" rx="3"/><path d="M 22 44 C 32 60 24 80 8 84" stroke="currentColor" stroke-width="5" fill="none" stroke-linecap="round"/><circle cx="0" cy="85" r="7"/></g></defs><use href="#sab" transform="translate(0 -4) rotate(38)"/><use href="#sab" transform="translate(0 -4) scale(-1 1) rotate(38)"/></svg>`;

export function logo(cls = 'logo') {
  return h('div', { class: cls, html: LOGO_SVG });
}

const ERRORS = {
  name_length: 'Der Name muss 2 bis 16 Zeichen lang sein.',
  pin_format: 'Die PIN muss aus genau 4 Ziffern bestehen.',
  color_format: 'Bitte wähle eine Farbe.',
  emoji_format: 'Bitte wähle ein Emoji.',
  name_taken: 'Diesen Namen gibt es schon.',
  emoji_taken: 'Dieses Emoji hat schon jemand.',
  color_taken: 'Diese Farbe ist schon vergeben.',
  not_logged_in: 'Du bist nicht mehr angemeldet. Bitte neu anmelden.',
  locked: 'Zu viele falsche Versuche. Warte 5 Minuten.',
  you_busy: 'Du bist noch in einem laufenden Spiel.',
  opponent_busy: 'Dein Gegner ist gerade in einem anderen Spiel.',
  challenge_expired: 'Die Herausforderung ist abgelaufen.',
  not_your_turn: 'Du bist nicht dran.',
  column_full: 'Diese Spalte ist voll.',
  match_over: 'Das Spiel ist schon vorbei.',
  unknown_game: 'Dieses Spiel gibt es noch nicht.',
  bad_column: 'Ungültige Spalte.',
  invalid_fleet: 'Die Aufstellung ist ungültig (1 Feld Abstand!).',
  already_shot: 'Da hast du schon hingeschossen.',
  bad_cell: 'Ungültiges Feld.',
  fleet_failed: 'Die Flotte konnte nicht gesetzt werden.',
  unknown_match: 'Dieses Spiel gibt es nicht mehr.',
  too_late: 'Zu spät – die Zeit war schon um.',
  bad_answer: 'Ungültige Antwort.',
  quiz_unavailable: 'Keine Quiz-Fragen gefunden – bitte das Datenbank-Update ausführen.',
  too_early: 'Das ging zu schnell – das Rennen läuft noch.',
  bad_item: 'Ungültiges Symbol.',
};

export function errorText(err) {
  const msg = (err && err.message) || String(err);
  for (const [code, text] of Object.entries(ERRORS)) if (msg.includes(code)) return text;
  if (/fetch|network|Failed/i.test(msg)) return 'Keine Verbindung. Bitte Internet prüfen.';
  return 'Fehler: ' + msg;
}

// Zeitstempel robust einlesen. Die Datenbank liefert je nach Weg
// "2026-12-15T13:08:00.123456+00:00" oder "2026-12-15T13:08:00.123456+00";
// das zweite Format versteht nicht jeder Browser (v. a. Safari).
export function ts(v) {
  if (v == null || v === '') return NaN;
  if (typeof v === 'number') return v;
  const m = /^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}(?::\d{2})?)(\.\d+)?\s*(Z|[+-]\d{2}(?::?\d{2})?)?$/i.exec(String(v).trim());
  if (!m) return Date.parse(v);
  const time = m[2].length === 5 ? m[2] + ':00' : m[2];
  const frac = m[3] ? (m[3] + '000').slice(0, 4) : '.000';
  let tz = (m[4] || 'Z').toUpperCase();
  if (/^[+-]\d{2}$/.test(tz)) tz += ':00';
  else if (/^[+-]\d{4}$/.test(tz)) tz = tz.slice(0, 3) + ':' + tz.slice(3);
  return Date.parse(`${m[1]}T${time}${frac}${tz}`);
}

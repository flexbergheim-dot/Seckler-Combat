// Kleine Helfer für die Oberfläche
import { LOGO_SVG, beerIcon } from './brand.js';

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

// Wie el.append(), lässt aber leere Teile (null/false) einfach weg
export function add(el, ...kids) {
  for (const c of kids.flat(Infinity)) if (c != null && c !== false) el.append(c);
  return el;
}

let toastTimer;
// msg: Text oder Teile mit Bildern, z. B. ['+1 Bier ', beerIcon()]
export function toast(msg, ms = 2800) {
  const t = document.getElementById('toast');
  if (typeof msg === 'string') t.textContent = msg;
  else t.replaceChildren(...[msg].flat().filter((x) => x != null && x !== false));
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

// Krone 👑 für den Sieger der zuletzt beendeten Season
let crownId = null;
export function setCrown(id) { crownId = id || null; }
export const hasCrown = (id) => !!id && id === crownId;
export const crownHolder = () => crownId;

// Name mit Emoji. link: antippen öffnet das Profil (meldet 'sc:profile' an die App)
export function nameTag(p, { big = false, link = false } = {}) {
  if (!p) return h('span', { class: 'name' }, '?');
  const gone = !!p.deleted_at;
  const tap = link && !gone && p.id;
  const el = h(tap ? 'button' : 'span', { class: 'nametag' + (big ? ' big' : '') + (tap ? ' tap' : '') + (gone ? ' gone' : '') },
    h('span', { class: 'emoji' }, p.emoji),
    h('span', { class: 'name', style: { color: p.color } }, p.name),
    hasCrown(p.id) ? h('span', { class: 'crown', title: 'Champion der letzten Season' }, '👑') : null);
  if (tap) {
    el.type = 'button';
    el.addEventListener('click', (e) => {
      e.stopPropagation();
      document.dispatchEvent(new CustomEvent('sc:profile', { detail: p.id }));
    });
  }
  return el;
}

// Umschalter wie [Season | Ewig | Archiv]
export function segmented(options, value, onChange) {
  const box = h('div', { class: 'seg' });
  const draw = (v) => {
    box.innerHTML = '';
    for (const [id, label] of options) {
      box.append(h('button', { class: 'seg-btn' + (id === v ? ' on' : ''), type: 'button', onclick: () => { draw(id); onChange(id); } }, label));
    }
  };
  draw(value);
  return box;
}

// Datum/Zeit auf Deutsch (Uhrzeit von Berlin)
const TZ = 'Europe/Berlin';
export function fmtDate(v, withYear = true) {
  const t = ts(v);
  if (Number.isNaN(t)) return '';
  return new Intl.DateTimeFormat('de-DE', { timeZone: TZ, day: '2-digit', month: '2-digit', ...(withYear ? { year: 'numeric' } : {}) }).format(t);
}
export function fmtDateTime(v) {
  const t = ts(v);
  if (Number.isNaN(t)) return '';
  return new Intl.DateTimeFormat('de-DE', { timeZone: TZ, day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }).format(t);
}
// Letzter Tag einer Season (sie endet um Mitternacht danach)
export function lastDay(endsAt) {
  const t = ts(endsAt);
  return Number.isNaN(t) ? '' : fmtDate(t - 60 * 1000);
}
// „noch 12 Tage 4 Std“ usw.
export function leftText(ms) {
  if (!(ms > 0)) return 'vorbei';
  const min = Math.floor(ms / 60000), hrs = Math.floor(min / 60), days = Math.floor(hrs / 24);
  if (days >= 2) return `${days} Tage ${hrs % 24} Std`;
  if (days === 1) return `1 Tag ${hrs % 24} Std`;
  if (hrs >= 1) return `${hrs} Std ${min % 60} Min`;
  if (min >= 1) return `${min} Min`;
  return 'unter 1 Min';
}
export const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`;
// Rennzeit wie „61,3 s“ – auf die Zehntelsekunde gerundet, genau wie der Server beim Vergleich rechnet
export const raceSecs = (ms) => `${(Math.round(ms / 100) / 10).toFixed(1).replace('.', ',')} s`;

// Bier-Betrag mit Flaschen-Bild dahinter, z. B. „3 [Flasche]“ oder „+2 [Flasche]“ (sign: Plus-Zeichen zeigen)
export function beerAmount(n, { sign = false, cls = 'beer-amt' } = {}) {
  return h('span', { class: cls }, `${sign && n > 0 ? '+' : ''}${n}\u00a0`, beerIcon());
}
export { beerIcon };

// Sansibar-Säbel (Grafik in brand.js)
export { LOGO_SVG };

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
  // Seasons, Shop, Admin
  not_admin: 'Das darf nur der Admin.',
  wrong_pin: 'Falsche PIN.',
  season_name: 'Der Season-Name muss 2 bis 30 Zeichen lang sein.',
  season_motto: 'Das Motto darf höchstens 80 Zeichen lang sein.',
  season_end: 'Bitte ein Enddatum ab morgen wählen (höchstens gut ein Jahr).',
  season_running: 'Es läuft noch eine Season. Eine neue geht erst nach ihrem Ende.',
  no_season: 'Gerade läuft keine Season.',
  emoji_exists: 'Dieses Emoji gibt es schon im Shop.',
  bad_items: 'Bitte jedes Season-Emoji mit Preis (1 bis 99 Bier) angeben.',
  bad_price: 'Der Preis muss zwischen 1 und 99 Bier liegen.',
  unknown_item: 'Dieses Emoji gibt es nicht mehr.',
  not_for_sale: 'Dieses Emoji kann man nicht kaufen.',
  sold_out: 'Ausverkauft – das gab es nur in einer früheren Season.',
  not_yet: 'Das gibt es erst ab Season 1.',
  already_owned: 'Das Emoji hast du schon.',
  not_enough_tokens: 'Dafür hast du nicht genug Bier.',
  season_closed: 'Diese Season ist schon abgeschlossen – ihre Emojis lassen sich nicht mehr ändern.',
  not_owned: 'Dieses Emoji gehört dir nicht.',
  no_reactions_left: 'Keine Emojis mehr übrig für dieses Spiel.',
  text_length: 'Die Ankündigung darf höchstens 300 Zeichen lang sein.',
  unknown_player: 'Diesen Spieler gibt es nicht mehr.',
  unknown_challenge: 'Diese Herausforderung gibt es nicht mehr.',
  self: 'Das geht nicht bei dir selbst.',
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

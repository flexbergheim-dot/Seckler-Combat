// Seckler Combat – Start, Anmeldung, Hauptbereich (Lobby + Tabs), Herausforderungen, Live-Verbindung
import { COLORS, GAMES, CHALLENGE_SECONDS } from './config.js';
import { h, add, toast, modal, closeAllModals, nameTag, logo, errorText, ts, hasCrown, crownHolder, leftText, beerIcon } from './ui.js';
import {
  S, sb, rpc, on, loadPlayers, playersAge, livePlayers, loadStatus, loadSeasons, loadAnnouncement, loadRenames,
  loadShop, seasonByNum, lastSeason,
} from './core.js';
import { openGame } from './match.js';
import { openInvite } from './invite.js';
import { renderTable, checkSeasonEvents } from './table.js';
import { renderProfile, changePin, editProfile } from './profile.js';
import { renderRules, renderGamePage, maybeTutorial } from './rules.js';
import { renderShop } from './shop.js';
import { renderAdmin } from './admin.js';
import { emojiRow, showReaction, emojiRain, beerRain, sabreClash } from './emojis.js';
import { foundEgg } from './eggs.js';
import { LOCKUP_SVG, WORDMARK_SVG, installBrand } from './brand.js';

// für ältere Teile, die noch hier importieren
export { S, sb, rpc, loadPlayers };

const app = document.getElementById('app');

// Tabs unten (Reihenfolge = Anzeige). Neue Tabs: hier eintragen.
const TABS = [
  { id: 'lobby', icon: '⚔️', label: 'Lobby', render: (el) => renderLobby(el) },
  { id: 'table', icon: '🏆', label: 'Tabelle', render: (el) => renderTable(el) },
  { id: 'rules', icon: '📖', label: 'Spielregeln', render: (el) => renderRules(el) },
  { id: 'shop', icon: '🛒', label: 'Shop', render: (el) => renderShop(el) },
];
// Unterseiten (mit „‹ Zurück“)
const PAGES = {
  profile: (el, p) => renderProfile(el, p.id),
  admin: (el) => renderAdmin(el),
  game: (el, p) => renderGamePage(el, p.game),
};

// ---------------------------------------------------------------------
// Start
// ---------------------------------------------------------------------
async function boot() {
  installBrand();
  try {
    await loadPlayers();
  } catch (e) { showOffline(); return; }
  if (S.token) {
    let id;
    try { id = await rpc('whoami', { p_token: S.token }); } catch (e) { showOffline(); return; }
    if (id) {
      if (!S.players.has(id)) await loadPlayers().catch(() => {});
      S.me = S.players.get(id) || null;
    }
    if (!S.me || S.me.deleted_at) { S.me = null; S.token = null; localStorage.removeItem('sc_token'); }
  }
  if (S.me) enterApp();
  else showWelcome();
}

// Startseite: Säbel, SECKLER COMBAT, SYLT
const lockup = () => h('h1', { class: 'lockup', html: LOCKUP_SVG });

function showOffline() {
  app.innerHTML = '';
  app.append(h('div', { class: 'screen welcome' },
    lockup(),
    h('p', { class: 'center' }, 'Keine Verbindung zum Server.'),
    h('p', { class: 'muted center small' }, 'Prüfe dein Internet. Klappt es länger nicht, sag dem Admin Bescheid.'),
    h('button', { class: 'btn', onclick: () => { app.innerHTML = ''; boot(); } }, 'Nochmal versuchen')));
}

// Uhr mit dem Server abgleichen, damit Countdowns auf allen Handys gleich laufen
async function syncClock() {
  try {
    const t0 = Date.now();
    const now = await rpc('server_time', {});
    const t = ts(now);
    if (!Number.isNaN(t)) S.timeOffset = t - (t0 + Date.now()) / 2;
  } catch (e) { /* ohne Abgleich weiter */ }
}

// Spielerliste im Hintergrund auffrischen (neue Kollegen tauchen ohne Neustart auf)
async function refreshPlayers(force = false) {
  if (!force && playersAge() < 30000) return;
  const sig = () => [...S.players.values()].map((p) => [p.id, p.name, p.emoji, p.color, p.deleted_at ? 'x' : ''].join('|')).sort().join();
  const before = sig();
  try { await loadPlayers(); } catch (e) { return; }
  if (S.me && S.me.deleted_at) { localStorage.removeItem('sc_token'); location.reload(); return; }
  if (before !== sig() && lobbyVisible()) renderMain();
}

// ---------------------------------------------------------------------
// Willkommen / Login / Registrierung
// ---------------------------------------------------------------------
function showWelcome() {
  app.innerHTML = '';
  const list = livePlayers();
  app.append(h('div', { class: 'screen welcome' },
    lockup(),
    list.length
      ? h('div', {},
          h('p', { class: 'muted center' }, 'Wer bist du?'),
          h('div', { class: 'player-grid' }, list.map((p) =>
            h('button', { class: 'player-tile', onclick: () => showPin(p) },
              h('span', { class: 'emoji' }, p.emoji),
              h('span', { class: 'name', style: { color: p.color } }, p.name)))))
      : h('p', { class: 'muted center' }, 'Noch niemand da. Sei der Erste!'),
    h('button', { class: 'btn ghost', onclick: showRegister }, '+ Neu hier? Registrieren'),
  ));
}

function showPin(player) {
  let pin = '';
  const dots = h('div', { class: 'pin-dots' });
  const msg = h('p', { class: 'pin-msg' }, ' ');
  const draw = () => {
    dots.innerHTML = '';
    for (let i = 0; i < 4; i++) dots.append(h('span', { class: 'dot' + (i < pin.length ? ' on' : '') }));
  };
  draw();
  let busy = false;
  const press = async (k) => {
    if (busy) return;
    if (k === '⌫') pin = pin.slice(0, -1);
    else if (pin.length < 4) pin += k;
    draw();
    if (pin.length === 4) {
      busy = true;
      try {
        const res = await rpc('login', { p_player: player.id, p_pin: pin });
        if (res.error) {
          msg.textContent = 'Falsche PIN';
          dots.classList.add('shake');
          setTimeout(() => dots.classList.remove('shake'), 400);
          pin = ''; draw();
        } else {
          S.token = res.token;
          localStorage.setItem('sc_token', res.token);
          S.me = player;
          closeAllModals();
          enterApp();
        }
      } catch (e) {
        msg.textContent = errorText(e);
        pin = ''; draw();
      }
      busy = false;
    }
  };
  const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', '⌫'];
  modal(h('div', { class: 'pin-box' },
    nameTag(player, { big: true }),
    h('p', { class: 'muted' }, 'PIN eingeben'),
    dots, msg,
    h('div', { class: 'pinpad' }, keys.map((k) =>
      k ? h('button', { class: 'key', onclick: () => press(k) }, k) : h('span')))));
}

export function isSingleEmoji(s) {
  s = (s || '').trim();
  if (!s || !/\p{Extended_Pictographic}|\p{Regional_Indicator}/u.test(s)) return false;
  if (typeof Intl !== 'undefined' && Intl.Segmenter) {
    return [...new Intl.Segmenter('de', { granularity: 'grapheme' }).segment(s)].length === 1;
  }
  return [...s].length <= 8 && !/[\p{L}\p{N}\s]/u.test(s);
}

async function showRegister() {
  await loadPlayers().catch(() => {});
  // Emoji und Farbe von gelöschten Spielern sind wieder frei
  const usedEmoji = new Set(livePlayers().map((p) => p.emoji));
  const usedColor = new Set(livePlayers().map((p) => p.color.toUpperCase()));
  let color = null;

  const nameIn = h('input', { class: 'input', maxlength: 16, placeholder: 'Dein Name', autocomplete: 'off' });
  const emojiIn = h('input', { class: 'input emoji-input', maxlength: 16, placeholder: '🙂', autocomplete: 'off' });
  const emojiHint = h('p', { class: 'hint' }, 'Tippe ins Feld und wähle ein Emoji aus deiner Tastatur.');
  const pin1 = h('input', { class: 'input', type: 'password', inputmode: 'numeric', maxlength: 4, placeholder: '••••', autocomplete: 'off' });
  const pin2 = h('input', { class: 'input', type: 'password', inputmode: 'numeric', maxlength: 4, placeholder: '••••', autocomplete: 'off' });
  const err = h('p', { class: 'error' });
  const preview = h('div', { class: 'preview' });

  const updatePreview = () => {
    const e = emojiIn.value.trim();
    preview.innerHTML = '';
    preview.append(h('span', { class: 'emoji' }, isSingleEmoji(e) ? e : '❔'),
      h('span', { class: 'name', style: { color: color || '#fff' } }, nameIn.value.trim() || 'Dein Name'));
    if (e && !isSingleEmoji(e)) emojiHint.textContent = 'Bitte genau ein Emoji.';
    else if (usedEmoji.has(e)) emojiHint.textContent = 'Dieses Emoji ist schon vergeben.';
    else emojiHint.textContent = 'Tippe ins Feld und wähle ein Emoji aus deiner Tastatur.';
  };
  nameIn.addEventListener('input', updatePreview);
  emojiIn.addEventListener('input', updatePreview);

  const swatches = h('div', { class: 'colors' }, COLORS.map(([label, tones]) =>
    h('div', { class: 'color-row' },
      h('span', { class: 'color-label' }, label),
      tones.map((c) => {
        const taken = usedColor.has(c.toUpperCase());
        const b = h('button', { class: 'swatch' + (taken ? ' taken' : ''), style: { background: c }, disabled: taken, title: taken ? 'vergeben' : c });
        b.addEventListener('click', () => {
          color = c;
          swatches.querySelectorAll('.swatch').forEach((x) => x.classList.remove('sel'));
          b.classList.add('sel');
          updatePreview();
        });
        return b;
      }))));

  const submit = async (btn) => {
    err.textContent = '';
    const name = nameIn.value.trim();
    const emoji = emojiIn.value.trim();
    if (name.length < 2) return (err.textContent = 'Der Name muss mindestens 2 Zeichen haben.');
    if (!isSingleEmoji(emoji)) return (err.textContent = 'Bitte wähle genau ein Emoji.');
    if (usedEmoji.has(emoji)) return (err.textContent = 'Dieses Emoji hat schon jemand.');
    if (!color) return (err.textContent = 'Bitte wähle eine Farbe.');
    if (!/^\d{4}$/.test(pin1.value)) return (err.textContent = 'Die PIN muss aus 4 Ziffern bestehen.');
    if (pin1.value !== pin2.value) return (err.textContent = 'Die beiden PINs stimmen nicht überein.');
    btn.disabled = true;
    try {
      const res = await rpc('register', { p_name: name, p_emoji: emoji, p_color: color, p_pin: pin1.value });
      S.token = res.token;
      localStorage.setItem('sc_token', res.token);
      await loadPlayers();
      S.me = S.players.get(res.player_id);
      // Siegerehrungen und Season-Starts von vorher nicht nachträglich zeigen
      try { localStorage.setItem('sc_joined', String(Date.now())); } catch { /* egal */ }
      enterApp();
      welcomeGift();
    } catch (e) {
      err.textContent = errorText(e);
      btn.disabled = false;
    }
  };

  updatePreview();
  app.innerHTML = '';
  const btn = h('button', { class: 'btn', onclick: () => submit(btn) }, 'Los geht\'s');
  app.append(h('div', { class: 'screen register' },
    h('button', { class: 'back', onclick: showWelcome }, '‹ Zurück'),
    h('h2', {}, 'Neu registrieren'),
    preview,
    h('label', {}, 'Name'), nameIn,
    h('label', {}, 'Dein Emoji'), emojiIn, emojiHint,
    h('label', {}, 'Deine Farbe'), swatches,
    h('label', {}, 'PIN (4 Ziffern)'), pin1,
    h('label', {}, 'PIN wiederholen'), pin2,
    err, btn,
    h('p', { class: 'hint center' }, 'Merk dir deine PIN gut. Vergessen? Dann hilft der Admin.'),
  ));
}

// Nach der Registrierung: Begrüßung mit dem Startgeschenk (3 Bier)
function welcomeGift() {
  const close = modal(h('div', { class: 'welcome-pop center' },
    h('p', { class: 'announce-pop-icon' }, '🎉'),
    h('h2', { class: 'welcome-title' }, 'Herzlich willkommen bei Seckler Combat!'),
    h('p', { class: 'welcome-gift' }, 'Als Willkommensgeschenk bekommst du ', h('b', { class: 'nowrap' }, '3 Bier\u00a0', beerIcon()), '.'),
    h('p', {}, 'Mit Bier kaufst du dir im Shop neue Emojis. Durch Spielen verdienst du mehr – wie genau, steht unter Spielregeln.'),
    h('button', { class: 'btn', onclick: () => close() }, 'Los geht’s')),
  { dismissable: false, onClose: () => refreshStatus() });   // danach z. B. eine Ankündigung zeigen
  if (navigator.vibrate) navigator.vibrate(60);
}

// ---------------------------------------------------------------------
// Hauptbereich
// ---------------------------------------------------------------------
let pollTimer, clockTimer, statusTimer;
function enterApp() {
  startRealtime();
  syncClock();
  clearInterval(pollTimer);
  clearInterval(clockTimer);
  clearInterval(statusTimer);
  pollTimer = setInterval(pollLobby, 4000);
  clockTimer = setInterval(syncClock, 60000);
  statusTimer = setInterval(refreshStatus, 30000);
  pollLobby();
  renderMain();
  refreshStatus();
  loadShop().catch(() => {});
}

// Bier, Admin, Season und Ankündigung auffrischen
let statusBusy = false;
export async function refreshStatus() {
  if (!S.me || statusBusy) return;
  statusBusy = true;
  try {
    const crownBefore = crownHolder();
    await loadSeasons();
    if (crownHolder() !== crownBefore) {
      // Krone hat gewechselt (Siegerehrung): Lobby neu zeichnen, sonst nur oben das eigene Emoji
      if (lobbyVisible()) renderMain();
      else updateMyCrown();
    }
    await loadStatus();
    const annChanged = await loadAnnouncement();
    // jemand hat Name oder Emoji geändert: Spielerliste gleich mit auffrischen
    const renChanged = await loadRenames().catch(() => false);
    if (renChanged) await loadPlayers().catch(() => {});
    if ((annChanged || renChanged) && lobbyVisible()) renderMain();
    // erst Siegerehrung / Season-Start, danach die Ankündigung als Pop-up
    if (!(await checkSeasonEvents())) showAnnouncement();
    nightOwl();
  } catch (e) {
    // Anmeldung gilt nicht mehr (PIN woanders geändert oder vom Admin zurückgesetzt): zurück zum Start
    if (/not_logged_in/.test(String(e && e.message)) && !S.inMatch) {
      localStorage.removeItem('sc_token');
      location.reload();
      return;
    }
  }
  statusBusy = false;
}

on('status', ({ seasonChanged }) => {
  document.querySelectorAll('.token-num').forEach((el) => { el.textContent = S.tokens ?? '–'; });
  if (seasonChanged && !S.inMatch && !S.practice && !S.pages.length && ['lobby', 'table', 'shop'].includes(S.tab)) renderMain();
});

export function renderMain() {
  if (S.inMatch || S.practice || !S.me) return;
  closeMenu();
  app.innerHTML = '';
  const content = h('main', { class: 'content' });
  const page = S.pages[S.pages.length - 1];
  app.append(topbar(), content,
    h('nav', { class: 'tabbar' }, TABS.map((t) =>
      h('button', { class: 'tab' + (S.tab === t.id ? ' active' : ''), onclick: () => goTab(t.id) },
        h('span', { class: 'tab-icon' }, t.icon), h('span', {}, t.label)))));
  if (page && PAGES[page.kind]) {
    content.append(h('button', { class: 'back', onclick: closePage }, '‹ Zurück'));
    PAGES[page.kind](content, page);
  } else {
    (TABS.find((t) => t.id === S.tab) || TABS[0]).render(content);
  }
}

function topbar() {
  return h('header', { class: 'topbar' },
    h('button', { class: 'brand', type: 'button', 'aria-label': 'Seckler Combat – zur Lobby', onclick: logoTap },
      logo('logo small'), h('span', { class: 'wordmark', html: WORDMARK_SVG })),
    tokenPill(),
    h('button', { class: 'me-btn', type: 'button', onclick: openMenu, 'aria-label': 'Menü' },
      S.me.emoji, hasCrown(S.me.id) ? h('span', { class: 'me-crown' }, '👑') : null));
}

// Säbel oben links: einmal tippen = zur Lobby (bzw. nach oben), zweimal schnell = die Säbel springen groß heraus.
// Und ganz schnell noch öfter … (Geheimnis, siehe eggs.js)
const LOGO = { double: 400, taps: 5, ms: 2500 };
let logoTimes = [];
function logoTap() {
  const now = Date.now();
  const prev = logoTimes[logoTimes.length - 1];
  logoTimes = logoTimes.filter((t) => now - t < LOGO.ms).concat(now);
  if (S.tab !== 'lobby' || S.pages.length) goTab('lobby');
  else if (window.scrollY > 0) window.scrollTo({ top: 0, behavior: 'smooth' });
  if (logoTimes.length >= LOGO.taps) {
    logoTimes = [];
    emojiRain('⚔️', 4);
    if (navigator.vibrate) navigator.vibrate([40, 60, 40]);
    foundEgg('logo');
  } else if (prev && now - prev < LOGO.double) {
    sabreClash();
  }
}

// Bier oben rechts: antippen = Shop. Lange drücken … (Geheimnis)
const HOLD_MS = 1200;
function tokenPill() {
  let timer = null;
  let held = false;
  const stop = () => { clearTimeout(timer); timer = null; };
  return h('button', {
    class: 'token-pill', type: 'button', 'aria-label': 'Dein Bier',
    onclick: () => { if (held) { held = false; return; } goTab('shop'); },
    onpointerdown: () => {
      held = false;
      stop();
      timer = setTimeout(() => {
        timer = null;
        held = true;
        beerRain();
        if (navigator.vibrate) navigator.vibrate([30, 50, 30, 50, 60]);
        foundEgg('prost');
      }, HOLD_MS);
    },
    onpointerup: stop, onpointercancel: stop, onpointerleave: stop,
    oncontextmenu: (e) => e.preventDefault(),
  }, beerIcon(), h('b', { class: 'token-num' }, S.tokens ?? '–'));
}

// Wer kurz nach Mitternacht (deutsche Zeit) in der App ist … (Geheimnis)
async function nightOwl() {
  if (S.inMatch || S.practice) return;
  const hm = new Intl.DateTimeFormat('de-DE', { timeZone: 'Europe/Berlin', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' })
    .format(new Date(Date.now() + S.timeOffset));
  if (!/^00:[0-2]\d$/.test(hm)) return;
  if (await foundEgg('owl')) emojiRain('🦉', 4);
}

function updateMyCrown() {
  const btn = document.querySelector('.me-btn');
  if (!btn || !S.me) return;
  const el = btn.querySelector('.me-crown');
  if (hasCrown(S.me.id) && !el) btn.append(h('span', { class: 'me-crown' }, '👑'));
  if (!hasCrown(S.me.id) && el) el.remove();
}

export function goTab(id) {
  const n = S.pages.length;
  S.pages = [];
  if (n && history.state && history.state.sc === 'page') history.go(-n);
  S.tab = id;
  renderMain();
  window.scrollTo(0, 0);
}

export function openPage(page) {
  closeAllModals();
  S.pages.push(page);
  history.pushState({ sc: 'page' }, '');
  renderMain();
  window.scrollTo(0, 0);
}

export function closePage() {
  if (history.state && history.state.sc === 'page') history.back();
  else { S.pages.pop(); renderMain(); }
}

// Zurück-Taste (Android) schließt Unterseiten
window.addEventListener('popstate', () => {
  if (S.ignorePop) { S.ignorePop = false; return; }
  if (S.inMatch || S.practice) return;
  if (S.pages.length) { S.pages.pop(); renderMain(); }
});

// Namen antippen = Profil öffnen
document.addEventListener('sc:profile', (e) => {
  if (S.inMatch || S.practice || !S.me || !S.players.has(e.detail)) return;
  const top = S.pages[S.pages.length - 1];
  if (top && top.kind === 'profile' && top.id === e.detail) return;
  openPage({ kind: 'profile', id: e.detail });
});

// ---------- Menü (eigenes Emoji oben rechts) ----------
let menuEl = null;
function openMenu() {
  if (menuEl) { closeMenu(); return; }
  const items = [
    ['👤', 'Mein Profil', () => openPage({ kind: 'profile', id: S.me.id })],
    ['✏️', 'Profil ändern', () => editProfile()],
    ['🔑', 'PIN ändern', () => changePin()],
    S.isAdmin ? ['🛠️', 'Admin', () => openPage({ kind: 'admin' })] : null,
    ['🚪', 'Abmelden', () => logout()],
  ].filter(Boolean);
  menuEl = h('div', { class: 'menu-back', onclick: (e) => { if (e.target === menuEl) closeMenu(); } },
    h('div', { class: 'menu', role: 'menu' },
      h('div', { class: 'menu-head' }, nameTag(S.me)),
      items.map(([icon, label, fn]) => h('button', {
        class: 'menu-item', type: 'button', role: 'menuitem',
        onclick: () => { closeMenu(); fn(); },
      }, h('span', { class: 'menu-icon' }, icon), label))));
  document.body.append(menuEl);
}
function closeMenu() {
  if (menuEl) menuEl.remove();
  menuEl = null;
}

// ---------------------------------------------------------------------
// Lobby
// ---------------------------------------------------------------------
// Kann ich diesen Kollegen gerade herausfordern?
export function canChallenge(p) {
  const st = S.online.get(p.id);
  return st === 'lobby' || (S.presenceOk === false && st !== 'playing');
}

function renderLobby(el) {
  const others = livePlayers().filter((p) => p.id !== S.me.id);
  const rank = (p) => (S.online.get(p.id) === 'lobby' ? 0 : S.online.has(p.id) ? 1 : 2);
  others.sort((a, b) => rank(a) - rank(b) || a.name.localeCompare(b.name));
  const onlineCount = others.filter((p) => S.online.has(p.id)).length;
  const presenceDown = S.presenceOk === false;

  add(el,
    h('h2', {}, 'Lobby'),
    seasonChip(),
    announcementBanner(),
    renameNotes(),
    presenceDown
      ? h('p', { class: 'warn small' }, 'Online-Anzeige gerade gestört – du kannst trotzdem jeden herausfordern.')
      : h('p', { class: 'muted' }, onlineCount ? `${onlineCount} ${onlineCount === 1 ? 'Kollege' : 'Kollegen'} online` : 'Gerade ist niemand online.'),
    others.length ? h('ul', { class: 'list' }, others.map((p) => {
      const st = S.online.get(p.id);
      return h('li', { class: 'row' + (st || presenceDown ? '' : ' offline') },
        h('span', { class: 'status ' + (st === 'lobby' ? 'on' : st ? 'busy' : 'off') }),
        nameTag(p, { link: true }),
        h('span', { class: 'spacer' }),
        canChallenge(p)
          ? h('button', { class: 'btn small', onclick: () => challengeDialog({ opponent: p }) }, 'Spielen')
          : h('span', { class: 'muted small' }, st ? 'im Spiel' : 'offline'));
    })) : h('p', { class: 'muted' }, 'Noch keine anderen Spieler registriert.'),
    h('button', { class: 'btn ghost invite-btn', onclick: openInvite }, 'Kollegen einladen'),
  );
}

// Kleiner Hinweis auf die laufende Season (antippen = Tabelle)
function seasonChip() {
  const s = seasonByNum(S.seasonNum);
  const last = lastSeason();
  let text;
  if (s && s.num === 0) text = ['🐣', 'Beta · Season 0', 'läuft, bis Season 1 startet'];
  else if (s) text = ['🏁', `Season ${s.num} · ${s.name}`, s.ends_at ? `noch ${leftText(ts(s.ends_at) - Date.now() - S.timeOffset)}` : ''];
  else if (last && last.closed_at) text = ['🏁', `Season ${last.num} ist vorbei`, 'die nächste startet bald'];
  else return null;
  const color = (s && s.color) || '#fff';
  return h('button', { class: 'season-chip', type: 'button', style: { borderColor: color }, onclick: () => goTab('table') },
    h('span', { class: 'chip-icon' }, text[0]),
    h('span', { class: 'chip-main', style: { color } }, text[1]),
    text[2] ? h('span', { class: 'chip-sub' }, text[2]) : null);
}

// Ankündigung vom Admin: springt bei jedem einmal groß auf (wer gerade spielt: nach dem Spiel)
// und steht danach als Streifen in der Lobby, bis man ihn mit ✕ wegklickt.
const annSeen = (a) => {
  try { return [localStorage.getItem('sc_ann_seen'), localStorage.getItem('sc_ann_closed')].includes(String(a.id)); }
  catch { return true; }
};
export function markAnnouncementSeen(id) {
  try { localStorage.setItem('sc_ann_seen', String(id)); } catch { /* egal */ }
}
function showAnnouncement() {
  const a = S.announcement;
  if (!a || !S.me || S.inMatch || S.practice || annSeen(a) || document.querySelector('.modal-back')) return;
  markAnnouncementSeen(a.id);
  const close = modal(h('div', { class: 'announce-pop center' },
    h('p', { class: 'announce-pop-icon' }, '📣'),
    h('p', { class: 'ceremony-kicker' }, 'Ankündigung'),
    h('p', { class: 'announce-pop-text' }, a.text),
    h('button', { class: 'btn', onclick: () => close() }, 'Alles klar')));
  if (navigator.vibrate) navigator.vibrate(60);
}

// Einen Tag lang: „🦊 Max heißt jetzt 🐺 Maxi“ (mehrere Wechsel: vom ältesten zum jetzigen Namen)
function renameNotes() {
  const first = new Map();
  for (const r of S.renames) if (!first.has(r.player_id)) first.set(r.player_id, r);
  const notes = [];
  for (const [pid, r] of first) {
    const p = S.players.get(pid);
    if (!p || p.deleted_at || pid === S.me.id) continue;
    if (p.name === r.old_name && p.emoji === r.old_emoji) continue; // wieder zurückgeändert
    notes.push(h('p', { class: 'rename-note' }, h('span', { class: 'rename-old' }, `${r.old_emoji} ${r.old_name}`), ' heißt jetzt ', nameTag(p, { link: true })));
  }
  return notes.length ? h('div', { class: 'rename-notes' }, notes) : null;
}

// Ankündigung als Streifen in der Lobby – jeder kann sie für sich wegklicken
function announcementBanner() {
  const a = S.announcement;
  if (!a) return null;
  let closed = null;
  try { closed = localStorage.getItem('sc_ann_closed'); } catch { /* egal */ }
  if (closed === String(a.id)) return null;
  const box = h('div', { class: 'announce' },
    h('span', { class: 'announce-icon' }, '📣'),
    h('p', { class: 'announce-text' }, a.text),
    h('button', {
      class: 'announce-x', type: 'button', 'aria-label': 'Schließen',
      onclick: () => { try { localStorage.setItem('sc_ann_closed', String(a.id)); } catch { /* egal */ } box.remove(); },
    }, '✕'));
  return box;
}

// ---------------------------------------------------------------------
// Herausfordern: Gegner oder Spiel wählen, optional ein Emoji mitschicken
// ---------------------------------------------------------------------
export async function challengeDialog({ opponent = null, game = null } = {}) {
  let item = null;
  const emoBox = S.owned.length
    ? h('div', { class: 'invite-emo' },
        h('p', { class: 'muted small' }, 'Emoji mitschicken? (optional)'),
        emojiRow(S.owned, { selectable: true, onPick: (it) => { item = it; } }))
    : null;

  const go = async (opp, g, close) => {
    close();
    const ok = await maybeTutorial(g);
    if (ok) sendChallenge(opp, g, item);
  };

  if (opponent) {
    const info = h('p', { class: 'muted center' }, '…');
    const close = modal(h('div', {},
      h('h3', { class: 'center' }, 'Gegen ', nameTag(opponent)),
      info,
      emoBox,
      h('div', { class: 'game-list' }, GAMES.map((g) =>
        h('button', {
          class: 'game-btn' + (g.ready ? '' : ' soon'), disabled: !g.ready,
          onclick: () => go(opponent, g.id, close),
        }, h('span', { class: 'game-icon' }, g.icon), h('span', {}, g.name), g.ready ? null : h('small', {}, 'bald')))),
    ));
    try {
      const all = await pairInfos();
      const p = all.players[opponent.id];
      info.textContent = !p ? ''
        : p.ranked ? `Wertungsspiel ${p.next} von ${all.limit} – zählt für die Tabelle`
        : `Freundschaftsspiel – ${all.limit}er-Limit erreicht. Es zählt wieder ab ${all.reset_hour} Uhr `
          + 'oder sobald einer von euch gegen jemand anderen gespielt hat.';
      info.className = 'center ' + (p && p.ranked ? 'ok' : 'warn');
    } catch (e) { info.textContent = ''; }
    return;
  }

  // Spiel steht fest (aus den Spielregeln): Gegner wählen
  const g = GAMES.find((x) => x.id === game);
  const others = livePlayers().filter((p) => p.id !== S.me.id && canChallenge(p))
    .sort((a, b) => a.name.localeCompare(b.name));
  let close = null;
  const tags = new Map();   // pro Kollege: „Wertung 2/3“ bzw. „Freundschaft“
  close = modal(h('div', {},
    h('h3', { class: 'center' }, `${g.icon} ${g.name}`),
    h('p', { class: 'muted center' }, others.length ? 'Gegen wen?' : 'Gerade ist niemand online.'),
    others.length ? emoBox : null,
    others.length
      ? h('div', { class: 'game-list' }, others.map((p) => {
          const tag = h('small', {});
          tags.set(p.id, tag);
          return h('button', { class: 'game-btn', onclick: () => go(p, game, close) }, nameTag(p), tag);
        }))
      : h('button', { class: 'btn ghost', onclick: () => { close(); openInvite(); } }, 'Kollegen einladen'),
  ));
  if (!others.length) return;
  try {
    const all = await pairInfos();
    for (const [id, tag] of tags) {
      const p = all.players[id];
      if (!p) continue;
      tag.textContent = p.ranked ? `Wertung ${p.next}/${all.limit}` : 'Freundschaft';
      tag.className = p.ranked ? 'ok' : 'warn';
    }
  } catch (e) { /* dann eben ohne */ }
}

// 3er-Regel (siehe supabase/setup.sql): gegen jeden Kollegen „Wertungsspiel 2 von 3“ bzw. Freundschaftsspiel
// → { limit: 3, reset_hour: 0, players: { <id>: { ranked: true, next: 2 } } }
function pairInfos() {
  return rpc('pair_infos', { p_token: S.token });
}

let challengeBusy = false;
export async function sendChallenge(opponent, game, item = null) {
  if (S.outgoing || challengeBusy) return;
  challengeBusy = true;
  try {
    const args = { p_token: S.token, p_to: opponent.id, p_game: game };
    if (item) args.p_item = item.id;
    const id = await rpc('send_challenge', args);
    let left = CHALLENGE_SECONDS;
    const counter = h('span', {}, left);
    const g = GAMES.find((x) => x.id === game);
    const close = modal(h('div', { class: 'center' },
      h('h3', {}, 'Warte auf ', nameTag(opponent)),
      h('p', { class: 'muted' }, `${g.icon} ${g.name}`, item ? ` · mit ${item.emoji}` : ''),
      h('p', { class: 'countdown' }, counter),
      h('button', { class: 'btn ghost', onclick: () => cancelOutgoing(true) }, 'Abbrechen')),
      { dismissable: false });
    const timer = setInterval(() => {
      left -= 1;
      counter.textContent = left;
      if (left <= 0) { cancelOutgoing(true); toast(`${opponent.name} hat nicht reagiert.`); }
    }, 1000);
    S.outgoing = { id, close, timer, opponent };
  } catch (e) {
    toast(errorText(e));
  } finally {
    challengeBusy = false;
  }
}

function cancelOutgoing(tellServer) {
  const o = S.outgoing;
  if (!o) return;
  S.outgoing = null;
  clearInterval(o.timer);
  o.close();
  if (tellServer) rpc('cancel_challenge', { p_token: S.token, p_challenge: o.id }).catch(() => {});
}

function onOutgoingUpdate(row) {
  if (!S.outgoing || S.outgoing.id !== row.id) return;
  if (row.status === 'accepted' && row.match_id) { cancelOutgoing(false); openMatch(row.match_id); }
  else if (row.status === 'declined') { const n = S.outgoing.opponent.name; cancelOutgoing(false); toast(`${n} hat abgelehnt.`); }
  else if (row.status === 'cancelled') { const n = S.outgoing.opponent.name; cancelOutgoing(false); toast(`${n} kann gerade nicht.`); }
}

function dropIncoming() {
  const inc = S.incoming;
  if (!inc) return;
  S.incoming = null;
  clearInterval(inc.timer);
  inc.close();
}

function onIncoming(row) {
  if (row.status !== 'pending') {
    if (S.incoming && S.incoming.id === row.id) dropIncoming();
    return;
  }
  if (S.handled.has(row.id) || S.incoming || (S.inMatch && !S.matchOver)) return;
  const from = S.players.get(row.from_player);
  if (!from) {
    loadPlayers().then(() => { if (S.players.has(row.from_player)) onIncoming(row); }).catch(() => {});
    return;
  }
  const g = GAMES.find((x) => x.id === row.game) || { icon: '🎮', name: row.game };
  let age = (Date.now() + S.timeOffset - ts(row.created_at)) / 1000;
  if (!Number.isFinite(age) || age < 0) age = 0;
  if (age > CHALLENGE_SECONDS) return;
  let left = Math.max(1, Math.round(CHALLENGE_SECONDS - age));
  S.handled.add(row.id);

  const counter = h('span', {}, left);
  const respond = async (accept) => {
    if (!S.incoming || S.incoming.id !== row.id) return;
    dropIncoming();
    try {
      const matchId = await rpc('respond_challenge', { p_token: S.token, p_challenge: row.id, p_accept: accept });
      if (accept && matchId) openMatch(matchId);
      else if (accept) toast('Das Spiel konnte nicht starten – zu spät oder dein Gegner spielt schon.');
    } catch (e) { toast(errorText(e)); }
  };
  if (navigator.vibrate) navigator.vibrate([150, 80, 150]);
  closeMenu();
  const rankLine = h('p', { class: 'rank-line small' });
  const close = modal(h('div', { class: 'center' },
    h('p', { class: 'big-emoji' }, from.emoji),
    h('h3', {}, nameTag(from), ' fordert dich heraus!'),
    h('p', {}, `${g.icon} ${g.name}`),
    rankLine,
    row.emoji ? h('p', { class: 'invite-gift' }, h('span', { class: `gift-emoji t${row.emoji_tier || 1}` }, row.emoji)) : null,
    h('p', { class: 'countdown' }, counter),
    h('div', { class: 'btn-row' },
      h('button', { class: 'btn ghost', onclick: () => respond(false) }, 'Ablehnen'),
      h('button', { class: 'btn', onclick: () => respond(true) }, 'Annehmen'))),
    { dismissable: false });
  if (row.emoji) showReaction({ emoji: row.emoji, tier: row.emoji_tier || 1, from });
  const timer = setInterval(() => {
    left -= 1;
    counter.textContent = left;
    if (left <= 0 && S.incoming && S.incoming.id === row.id) dropIncoming();
  }, 1000);
  S.incoming = { id: row.id, close, timer };
  pairInfos().then((all) => {
    const p = all.players[from.id];
    if (!p) return;
    rankLine.textContent = p.ranked ? `Wertungsspiel ${p.next} von ${all.limit}` : 'Freundschaftsspiel – zählt nicht';
    rankLine.className = 'rank-line small ' + (p.ranked ? 'ok' : 'warn');
  }).catch(() => {});
}

// Fallback, falls ein Live-Update verloren geht
async function pollLobby() {
  if (!S.me || document.hidden) return;
  refreshPlayers();
  try {
    const id = S.me.id;
    if (!S.inMatch || S.matchOver) {
      const { data: act } = await sb.from('matches').select('id').eq('status', 'active')
        .or(`p1.eq.${id},p2.eq.${id}`).limit(1);
      if (act && act.length && act[0].id !== S.inMatch) { openMatch(act[0].id); return; }
      const since = new Date(Date.now() + S.timeOffset - (CHALLENGE_SECONDS + 5) * 1000).toISOString();
      const { data: inc } = await sb.from('challenges').select('*').eq('to_player', id).eq('status', 'pending')
        .gte('created_at', since).order('created_at', { ascending: false }).limit(1);
      if (inc && inc.length) onIncoming(inc[0]);
    }
    if (S.outgoing) {
      const { data } = await sb.from('challenges').select('*').eq('id', S.outgoing.id).single();
      if (data) onOutgoingUpdate(data);
    }
  } catch (e) { /* still */ }
}

// ---------------------------------------------------------------------
// Live-Verbindung: wer ist online + Herausforderungen
// ---------------------------------------------------------------------
function lobbyVisible() { return S.tab === 'lobby' && !S.pages.length && !S.inMatch && !S.practice; }

function startRealtime() {
  if (S.lobbyChannel) sb.removeChannel(S.lobbyChannel);
  if (S.challengeChannel) sb.removeChannel(S.challengeChannel);

  const ch = sb.channel('lobby', { config: { presence: { key: S.me.id } } });
  ch.on('presence', { event: 'sync' }, () => {
    const st = ch.presenceState();
    S.online = new Map();
    for (const [pid, metas] of Object.entries(st)) {
      if (pid === S.me.id) continue;
      S.online.set(pid, metas.some((m) => m.status === 'playing') ? 'playing' : 'lobby');
      if (!S.players.has(pid)) loadPlayers().then(() => lobbyVisible() && renderMain());
    }
    if (lobbyVisible()) renderMain();
  });
  ch.subscribe((status) => {
    if (status === 'SUBSCRIBED') { S.presenceOk = true; trackPresence(); }
    else if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') S.presenceOk = false;
    else return;
    if (lobbyVisible()) renderMain();
  });
  S.lobbyChannel = ch;

  S.challengeChannel = sb.channel('challenges-' + S.me.id)
    .on('postgres_changes', { event: '*', schema: 'public', table: 'challenges', filter: `to_player=eq.${S.me.id}` },
      (p) => p.new && onIncoming(p.new))
    .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'challenges', filter: `from_player=eq.${S.me.id}` },
      (p) => p.new && onOutgoingUpdate(p.new))
    .subscribe();
}

export function trackPresence() {
  if (S.lobbyChannel) S.lobbyChannel.track({ status: S.inMatch && !S.matchOver ? 'playing' : 'lobby' }).catch(() => {});
}

document.addEventListener('visibilitychange', () => {
  if (!document.hidden && S.me) { trackPresence(); syncClock(); pollLobby(); refreshStatus(); }
});

// ---------------------------------------------------------------------
// Spiel öffnen
// ---------------------------------------------------------------------
export function openMatch(matchId) {
  if (S.inMatch === matchId) return;
  if (S.game) { S.game.destroy(); S.game = null; }
  dropIncoming();
  if (S.outgoing) cancelOutgoing(false);
  closeAllModals();
  closeMenu();
  S.pages = [];
  S.inMatch = matchId;
  S.matchOver = false;
  trackPresence();
  S.game = openGame(app, matchId, {
    onFinished: () => { S.matchOver = true; trackPresence(); },
    onExit: () => {
      S.game = null;
      S.inMatch = null;
      S.matchOver = false;
      trackPresence();
      S.tab = 'lobby';
      renderMain();
      refreshStatus();
    },
  });
  window.scrollTo(0, 0); // Spiel immer von oben zeigen (auch wenn die Lobby gerade runtergescrollt war)
}

async function logout() {
  if (!confirm('Wirklich abmelden?')) return;
  try { await rpc('logout', { p_token: S.token }); } catch (e) { /* egal */ }
  localStorage.removeItem('sc_token');
  location.reload();
}

if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(() => {});
boot();

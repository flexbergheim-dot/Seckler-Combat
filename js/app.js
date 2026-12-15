import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.120.1/+esm';
import { SUPABASE_URL, SUPABASE_KEY, COLORS, GAMES, CHALLENGE_SECONDS } from './config.js';
import { h, toast, modal, closeAllModals, nameTag, logo, errorText, ts } from './ui.js';
import { openGame } from './match.js';
import { openInvite } from './invite.js';

const sb = createClient(SUPABASE_URL, SUPABASE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const app = document.getElementById('app');

export const S = {
  token: localStorage.getItem('sc_token'),
  me: null,
  players: new Map(),
  online: new Map(), // player_id -> status ('lobby' | 'playing')
  tab: 'lobby',
  inMatch: null,     // match id
  matchOver: false,  // Ergebnis wird gerade angezeigt
  game: null,        // laufendes Spiel ({ destroy })
  incoming: null,    // { id, close, timer }
  outgoing: null,    // { id, close, timer, opponent }
  handled: new Set(),// schon angezeigte Herausforderungen
  presenceOk: null,  // null = verbindet, true = ok, false = gestört
  timeOffset: 0,
  lobbyChannel: null,
  challengeChannel: null,
};

export async function rpc(name, args) {
  const { data, error } = await sb.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}

export { sb };

// ---------------------------------------------------------------------
// Start
// ---------------------------------------------------------------------
async function boot() {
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
    if (!S.me) { S.token = null; localStorage.removeItem('sc_token'); }
  }
  if (S.me) enterApp();
  else showWelcome();
}

function showOffline() {
  app.innerHTML = '';
  app.append(h('div', { class: 'screen welcome' },
    logo('logo big'),
    h('h1', { class: 'title' }, 'SECKLER', h('br'), 'COMBAT'),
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
let lastPlayerLoad = 0;
async function refreshPlayers(force = false) {
  if (!force && Date.now() - lastPlayerLoad < 30000) return;
  const before = [...S.players.keys()].sort().join();
  try { await loadPlayers(); } catch (e) { return; }
  const after = [...S.players.keys()].sort().join();
  if (before !== after && S.tab === 'lobby' && !S.inMatch) renderMain();
}

export async function loadPlayers() {
  lastPlayerLoad = Date.now();
  const { data, error } = await sb.from('players').select('id,name,emoji,color,is_admin').order('name');
  if (error) throw error;
  S.players = new Map(data.map((p) => [p.id, p]));
  if (S.me) S.me = S.players.get(S.me.id) || S.me;
}

// ---------------------------------------------------------------------
// Willkommen / Login / Registrierung
// ---------------------------------------------------------------------
function showWelcome() {
  app.innerHTML = '';
  const list = [...S.players.values()];
  app.append(h('div', { class: 'screen welcome' },
    logo('logo big'),
    h('h1', { class: 'title' }, 'SECKLER', h('br'), 'COMBAT'),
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
  const msg = h('p', { class: 'pin-msg' }, ' ');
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

function isSingleEmoji(s) {
  s = (s || '').trim();
  if (!s || !/\p{Extended_Pictographic}|\p{Regional_Indicator}/u.test(s)) return false;
  if (typeof Intl !== 'undefined' && Intl.Segmenter) {
    return [...new Intl.Segmenter('de', { granularity: 'grapheme' }).segment(s)].length === 1;
  }
  return [...s].length <= 8 && !/[\p{L}\p{N}\s]/u.test(s);
}

async function showRegister() {
  await loadPlayers().catch(() => {});
  const usedEmoji = new Set([...S.players.values()].map((p) => p.emoji));
  const usedColor = new Set([...S.players.values()].map((p) => p.color.toUpperCase()));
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
      enterApp();
      toast('Willkommen bei Seckler Combat!');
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

// ---------------------------------------------------------------------
// Hauptbereich
// ---------------------------------------------------------------------
let pollTimer, clockTimer;
function enterApp() {
  startRealtime();
  syncClock();
  clearInterval(pollTimer);
  clearInterval(clockTimer);
  pollTimer = setInterval(pollLobby, 4000);
  clockTimer = setInterval(syncClock, 60000);
  pollLobby();
  renderMain();
}

export function renderMain() {
  if (S.inMatch) return;
  app.innerHTML = '';
  const tabs = [['lobby', '⚔️', 'Lobby'], ['table', '🏆', 'Tabelle'], ['profile', '👤', 'Profil']];
  const content = h('main', { class: 'content' });
  app.append(
    h('header', { class: 'topbar' },
      logo('logo small'),
      h('span', { class: 'brand' }, 'SECKLER COMBAT'),
      h('span', { class: 'me' }, S.me.emoji)),
    content,
    h('nav', { class: 'tabbar' }, tabs.map(([id, icon, label]) =>
      h('button', { class: 'tab' + (S.tab === id ? ' active' : ''), onclick: () => { S.tab = id; renderMain(); } },
        h('span', { class: 'tab-icon' }, icon), h('span', {}, label)))),
  );
  if (S.tab === 'lobby') renderLobby(content);
  if (S.tab === 'table') renderTable(content);
  if (S.tab === 'profile') renderProfile(content);
}

function renderLobby(el) {
  const others = [...S.players.values()].filter((p) => p.id !== S.me.id);
  const rank = (p) => (S.online.get(p.id) === 'lobby' ? 0 : S.online.has(p.id) ? 1 : 2);
  others.sort((a, b) => rank(a) - rank(b) || a.name.localeCompare(b.name));
  const onlineCount = others.filter((p) => S.online.has(p.id)).length;
  const presenceDown = S.presenceOk === false;

  el.append(
    h('h2', {}, 'Lobby'),
    presenceDown
      ? h('p', { class: 'warn small' }, 'Online-Anzeige gerade gestört – du kannst trotzdem jeden herausfordern.')
      : h('p', { class: 'muted' }, onlineCount ? `${onlineCount} ${onlineCount === 1 ? 'Kollege' : 'Kollegen'} online` : 'Gerade ist niemand online.'),
    others.length ? h('ul', { class: 'list' }, others.map((p) => {
      const st = S.online.get(p.id);
      const canChallenge = st === 'lobby' || (presenceDown && st !== 'playing');
      return h('li', { class: 'row' + (st || presenceDown ? '' : ' offline') },
        h('span', { class: 'status ' + (st === 'lobby' ? 'on' : st ? 'busy' : 'off') }),
        nameTag(p),
        h('span', { class: 'spacer' }),
        canChallenge
          ? h('button', { class: 'btn small', onclick: () => pickGame(p) }, 'Fordern')
          : h('span', { class: 'muted small' }, st ? 'im Spiel' : 'offline'));
    })) : h('p', { class: 'muted' }, 'Noch keine anderen Spieler registriert.'),
    h('button', { class: 'btn ghost invite-btn', onclick: openInvite }, 'Kollegen einladen'),
  );
}

async function pickGame(opponent) {
  const info = h('p', { class: 'muted center' }, '…');
  const close = modal(h('div', {},
    h('h3', { class: 'center' }, 'Gegen ', nameTag(opponent)),
    info,
    h('div', { class: 'game-list' }, GAMES.map((g) =>
      h('button', {
        class: 'game-btn' + (g.ready ? '' : ' soon'), disabled: !g.ready,
        onclick: () => { close(); sendChallenge(opponent, g.id); },
      }, h('span', { class: 'game-icon' }, g.icon), h('span', {}, g.name), g.ready ? null : h('small', {}, 'bald')))),
  ));
  try {
    const ranked = await rpc('pair_status', { p_token: S.token, p_other: opponent.id });
    info.textContent = ranked ? 'Wertungsspiel – zählt für die Tabelle' : 'Freundschaftsspiel – 3er-Limit erreicht. Spiel erst gegen jemand anderen, dann zählt es wieder.';
    info.className = 'center ' + (ranked ? 'ok' : 'warn');
  } catch (e) { info.textContent = ''; }
}

let challengeBusy = false;
export async function sendChallenge(opponent, game) {
  if (S.outgoing || challengeBusy) return;
  challengeBusy = true;
  try {
    const id = await rpc('send_challenge', { p_token: S.token, p_to: opponent.id, p_game: game });
    let left = CHALLENGE_SECONDS;
    const counter = h('span', {}, left);
    const g = GAMES.find((x) => x.id === game);
    const close = modal(h('div', { class: 'center' },
      h('h3', {}, 'Warte auf ', nameTag(opponent)),
      h('p', { class: 'muted' }, `${g.icon} ${g.name}`),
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
  const close = modal(h('div', { class: 'center' },
    h('p', { class: 'big-emoji' }, from.emoji),
    h('h3', {}, nameTag(from), ' fordert dich heraus!'),
    h('p', {}, `${g.icon} ${g.name}`),
    h('p', { class: 'countdown' }, counter),
    h('div', { class: 'btn-row' },
      h('button', { class: 'btn ghost', onclick: () => respond(false) }, 'Ablehnen'),
      h('button', { class: 'btn', onclick: () => respond(true) }, 'Annehmen'))),
    { dismissable: false });
  const timer = setInterval(() => {
    left -= 1;
    counter.textContent = left;
    if (left <= 0 && S.incoming && S.incoming.id === row.id) dropIncoming();
  }, 1000);
  S.incoming = { id: row.id, close, timer };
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
      if (!S.players.has(pid)) loadPlayers().then(() => S.tab === 'lobby' && renderMain());
    }
    if (S.tab === 'lobby') renderMain();
  });
  ch.subscribe((status) => {
    if (status === 'SUBSCRIBED') { S.presenceOk = true; trackPresence(); }
    else if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') S.presenceOk = false;
    else return;
    if (S.tab === 'lobby') renderMain();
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
  if (!document.hidden && S.me) { trackPresence(); syncClock(); pollLobby(); }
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
    },
  });
}

// ---------------------------------------------------------------------
// Tabelle
// ---------------------------------------------------------------------
async function renderTable(el) {
  el.append(h('h2', {}, 'Ewige Tabelle'));
  const box = h('div', {}, h('p', { class: 'muted' }, 'Lade…'));
  el.append(box);
  const { data, error } = await sb.from('leaderboard').select('*')
    .order('points', { ascending: false }).order('wins', { ascending: false })
    .order('games', { ascending: true }).order('name', { ascending: true });
  box.innerHTML = '';
  if (error) { box.append(h('p', { class: 'error' }, errorText(error))); return; }
  const medal = ['🥇', '🥈', '🥉'];
  box.append(
    h('table', { class: 'board-table' },
      h('thead', {}, h('tr', {}, ['#', 'Spieler', 'Sp', 'S', 'U', 'N', 'Pkt'].map((x) => h('th', {}, x)))),
      h('tbody', {}, data.map((r, i) => h('tr', { class: r.id === S.me.id ? 'mine' : '' },
        h('td', { class: 'rank' }, (r.points > 0 && medal[i]) || `${i + 1}.`),
        h('td', {}, nameTag(r)),
        h('td', {}, r.games), h('td', {}, r.wins), h('td', {}, r.draws), h('td', {}, r.losses),
        h('td', { class: 'pts' }, r.points))))),
    h('p', { class: 'hint' }, 'Sieg 3 · Unentschieden 1 · Niederlage 0. Freundschaftsspiele zählen nicht.'),
  );
}

// ---------------------------------------------------------------------
// Profil
// ---------------------------------------------------------------------
async function renderProfile(el) {
  const me = S.me;
  const stats = h('div', { class: 'stats' });
  const hist = h('div', {});
  el.append(
    h('div', { class: 'profile-head' }, h('div', { class: 'big-emoji' }, me.emoji),
      h('h2', { style: { color: me.color } }, me.name)),
    stats,
    h('h3', {}, 'Letzte Spiele'), hist,
    h('button', { class: 'btn ghost', onclick: logout }, 'Abmelden'),
  );
  const [{ data: lb }, { data: ms }] = await Promise.all([
    sb.from('leaderboard').select('*').eq('id', me.id).single(),
    sb.from('matches').select('*').eq('status', 'finished').or(`p1.eq.${me.id},p2.eq.${me.id}`)
      .order('finished_at', { ascending: false }).limit(10),
  ]);
  if (lb) {
    [['Punkte', lb.points], ['Spiele', lb.games], ['Siege', lb.wins], ['Unentsch.', lb.draws], ['Niederl.', lb.losses]]
      .forEach(([l, v]) => stats.append(h('div', { class: 'stat' }, h('b', {}, v), h('span', {}, l))));
  }
  if (!ms || !ms.length) { hist.append(h('p', { class: 'muted' }, 'Noch keine Spiele.')); return; }
  hist.append(h('ul', { class: 'list' }, ms.map((m) => {
    const opp = S.players.get(m.p1 === me.id ? m.p2 : m.p1);
    const res = m.is_draw ? ['U', 'draw'] : m.winner === me.id ? ['S', 'win'] : ['N', 'loss'];
    const g = GAMES.find((x) => x.id === m.game);
    return h('li', { class: 'row' },
      h('span', { class: 'result ' + res[1] }, res[0]),
      h('span', {}, g ? g.icon : '🎮'),
      h('span', {}, 'vs '), nameTag(opp),
      h('span', { class: 'spacer' }),
      m.ranked ? null : h('small', { class: 'muted' }, 'Freundschaft'));
  })));
}

async function logout() {
  try { await rpc('logout', { p_token: S.token }); } catch (e) { /* egal */ }
  localStorage.removeItem('sc_token');
  location.reload();
}

if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(() => {});
boot();

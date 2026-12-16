// Profil – das eigene und das von Kollegen (gleich aufgebaut) – „Profil ändern“ und „PIN ändern“
import { GAMES, COLORS } from './config.js';
import { h, add, modal, toast, nameTag, errorText, hasCrown, fmtDate } from './ui.js';
import { S, sb, rpc, ownedBy, seasonByNum, isBeta, tierOf, loadPlayers, livePlayers, loadRenames } from './core.js';
import { challengeDialog, canChallenge, isSingleEmoji, renderMain } from './app.js';
import { emojiRain } from './emojis.js';
import { foundEgg } from './eggs.js';

const MEDAL = { 1: '🥇', 2: '🥈', 3: '🥉' };

// Ergebnis eines Spiels aus Sicht von pid: ['S'|'U'|'N', css-Klasse]
export function resultOf(m, pid) {
  if (m.is_draw) return ['U', 'draw'];
  return m.winner === pid ? ['S', 'win'] : ['N', 'loss'];
}

// Platz nach Punkten (gleiche Punkte = gleicher Platz)
export function placeOf(rows, id) {
  const me = rows.find((r) => r.id === id);
  if (!me) return null;
  return 1 + rows.filter((r) => r.points > me.points).length;
}

// Großes Emoji im Profil: ganz schnell oft antippen … (Geheimnis, siehe eggs.js)
const FAN = { taps: 7, ms: 3000 };
function fanEmoji(emoji) {
  const el = h('div', { class: 'big-emoji tap-secret' }, emoji);
  let taps = [];
  el.addEventListener('click', () => {
    const now = Date.now();
    taps = taps.filter((t) => now - t < FAN.ms).concat(now);
    if (taps.length < FAN.taps) return;
    taps = [];
    emojiRain(emoji, 4);
    if (navigator.vibrate) navigator.vibrate([40, 60, 40]);
    foundEgg('fan');
  });
  return el;
}

export async function renderProfile(el, id) {
  const p = S.players.get(id);
  if (!p || p.deleted_at) {
    el.append(h('p', { class: 'muted' }, 'Diesen Spieler gibt es nicht mehr.'));
    return;
  }
  const mine = id === S.me.id;
  const trophyRow = h('div', { class: 'trophy-row' });
  const stats = h('div', { class: 'stats' });
  const seasonLine = h('p', { class: 'season-line', hidden: true });
  const h2hBox = h('div', { class: 'h2h', hidden: true });
  const perGame = h('div', {});
  const emoBox = h('div', {});
  const hist = h('div', {});

  add(el,
    h('div', { class: 'profile-head' },
      fanEmoji(p.emoji),
      h('h2', { style: { color: p.color } }, p.name, hasCrown(p.id) ? h('span', { class: 'crown-big', title: 'Champion der letzten Season' }, ' 👑') : null),
      trophyRow),
    !mine && canChallenge(p)
      ? h('button', { class: 'btn profile-play', onclick: () => challengeDialog({ opponent: p }) }, 'Spielen')
      : null,
    mine ? h('button', { class: 'btn ghost small profile-edit', onclick: () => editProfile() }, '✏️ Name, Emoji & Farbe ändern') : null,
    h('p', { class: 'stats-title' }, isBeta() ? 'Beta (Season 0)' : 'Ewige Tabelle'),
    stats, seasonLine,
    mine ? null : h('h3', {}, 'Bilanz gegen dich'),
    h2hBox,
    h('h3', {}, 'Statistik pro Spiel'), perGame,
    h('h3', {}, 'Emojis & Pokale'), emoBox,
    h('h3', {}, 'Letzte Spiele'), hist,
  );

  const seasonNum = S.seasonNum != null && S.seasonNum >= 1 ? S.seasonNum : null;
  const [lb, gb, tro, ms, sbRows, h2h, emojis] = await Promise.all([
    sb.from('leaderboard').select('*').eq('id', id).maybeSingle(),
    sb.from('game_board').select('*').eq('id', id),
    sb.from('trophies').select('*').eq('player_id', id).order('season', { ascending: false }),
    sb.from('matches').select('*').eq('status', 'finished').or(`p1.eq.${id},p2.eq.${id}`)
      .order('finished_at', { ascending: false }).limit(10),
    seasonNum != null ? sb.from('season_board').select('*').eq('season', seasonNum) : Promise.resolve({ data: null }),
    mine ? Promise.resolve(null) : rpc('h2h', { p_a: S.me.id, p_b: id }).catch(() => null),
    ownedBy(id).catch(() => []),
  ]);
  if (!el.isConnected) return;

  // Kopf: Pokale
  const trophies = (tro && tro.data) || [];
  for (const t of trophies) {
    const s = seasonByNum(t.season);
    trophyRow.append(h('span', { class: 'trophy', title: `Platz ${t.place} in Season ${t.season}${s ? ' – ' + s.name : ''}` }, MEDAL[t.place] || '🏅'));
  }

  // Zahlen (grün = Siege, gelb = Unentschieden, rot = Niederlagen)
  const r = (lb && lb.data) || { points: 0, games: 0, wins: 0, draws: 0, losses: 0 };
  [['Punkte', r.points, ''], ['Spiele', r.games, ''], ['Siege', r.wins, 'win'], ['Unentsch.', r.draws, 'draw'], ['Niederl.', r.losses, 'loss']]
    .forEach(([l, v, c]) => stats.append(h('div', { class: 'stat' + (c ? ' ' + c : '') }, h('b', {}, v), h('span', {}, l))));
  if (r.bonus > 0) stats.after(h('p', { class: 'hint stats-bonus' }, `🏆 Darin ${r.bonus} Extrapunkte für Season-Plätze.`));

  // Laufende Season
  if (sbRows && sbRows.data && sbRows.data.length) {
    const s = seasonByNum(seasonNum);
    const row = sbRows.data.find((x) => x.id === id);
    if (row) {
      const place = placeOf(sbRows.data, id);
      seasonLine.append(h('span', { class: 'season-dot', style: { background: (s && s.color) || '#fff' } }),
        `Season ${seasonNum}${s ? ' · ' + s.name : ''}: `,
        h('b', {}, row.points > 0 ? `Platz ${place}` : 'noch keine Punkte'),
        row.points > 0 ? ` · ${row.points} ${row.points === 1 ? 'Punkt' : 'Punkte'}` : '');
      seasonLine.hidden = false;
    }
  }

  // Direkter Vergleich
  if (h2h) {
    const total = (h2h.wins || 0) + (h2h.draws || 0) + (h2h.losses || 0);
    h2hBox.hidden = false;
    if (!total) h2hBox.append(h('p', { class: 'muted' }, 'Ihr hattet noch kein Wertungsspiel gegeneinander.'));
    else {
      h2hBox.append(h('div', { class: 'h2h-row' },
        h('div', { class: 'h2h-side' }, h('b', { class: 'c-win' }, h2h.wins || 0), h('span', {}, 'Du')),
        h('div', { class: 'h2h-mid' }, h('b', { class: 'c-draw' }, h2h.draws || 0), h('span', {}, 'Unentsch.')),
        h('div', { class: 'h2h-side' }, h('b', { class: 'c-loss' }, h2h.losses || 0), h('span', {}, p.name))),
        h('p', { class: 'hint center' }, `${total} ${total === 1 ? 'Wertungsspiel' : 'Wertungsspiele'} ${isBeta() ? 'in der Beta' : 'seit Season 1'} – Freundschaftsspiele zählen nicht`));
    }
  }

  // Pro Spiel
  const rows = (gb && gb.data) || [];
  const byGame = new Map(rows.map((x) => [x.game, x]));
  perGame.append(h('table', { class: 'board-table game-table' },
    h('thead', {}, h('tr', {}, ['Spiel', 'Sp', 'S', 'U', 'N', 'Pkt'].map((x) => h('th', {}, x)))),
    h('tbody', {}, GAMES.map((g) => {
      const x = byGame.get(g.id) || { games: 0, wins: 0, draws: 0, losses: 0, points: 0 };
      return h('tr', {},
        h('td', {}, `${g.icon} ${g.name}`),
        h('td', {}, x.games), h('td', { class: 'c-win' }, x.wins), h('td', { class: 'c-draw' }, x.draws),
        h('td', { class: 'c-loss' }, x.losses), h('td', { class: 'pts' }, x.points));
    }))),
    h('p', { class: 'hint' }, 'Nur Wertungsspiele. ' + (isBeta() ? 'Zählt seit dem Start (Beta).' : 'Zählt seit Season 1.')));

  // Emojis & Pokale
  if (trophies.length) {
    emoBox.append(h('ul', { class: 'list trophy-list' }, trophies.map((t) => {
      const s = seasonByNum(t.season);
      return h('li', { class: 'row' },
        h('span', { class: 'trophy-big' }, MEDAL[t.place] || '🏅'),
        h('span', {}, `Platz ${t.place} · Season ${t.season}${s ? ' – ' + s.name : ''}`),
        h('span', { class: 'spacer' }),
        h('span', { class: 'muted small' }, `${t.points} Pkt`));
    })));
  }
  if (emojis.length) {
    emoBox.append(h('div', { class: 'emo-grid' }, emojis.map((it) =>
      h('span', { class: `emo-chip t${tierOf(it)}`, title: it.kind === 'prize' ? `Sieger-Emoji Season ${it.season}` : `${it.price} Bier` },
        it.emoji, it.kind === 'prize' ? h('small', {}, '🏆') : null))));
  }
  if (!trophies.length && !emojis.length) {
    emoBox.append(h('p', { class: 'muted' }, mine ? 'Noch keine. Emojis gibt’s im Shop, Pokale am Ende einer Season.' : 'Noch keine.'));
  }

  // Letzte Spiele
  const list = (ms && ms.data) || [];
  if (!list.length) { hist.append(h('p', { class: 'muted' }, 'Noch keine Spiele.')); return; }
  hist.append(h('ul', { class: 'list' }, list.map((m) => {
    const opp = S.players.get(m.p1 === id ? m.p2 : m.p1);
    const [letter, cls] = resultOf(m, id);
    const g = GAMES.find((x) => x.id === m.game);
    return h('li', { class: 'row' },
      h('span', { class: 'result ' + cls }, letter),
      h('span', { title: g ? g.name : '' }, g ? g.icon : '🎮'),
      h('span', {}, 'vs '), nameTag(opp, { link: true }),
      h('span', { class: 'spacer' }),
      m.ranked ? h('small', { class: 'muted' }, fmtDate(m.finished_at, false)) : h('small', { class: 'muted' }, 'Freundschaft'));
  })));
}

// ---------------------------------------------------------------------
// Name, Emoji und Farbe ändern – jederzeit, mit denselben Regeln wie bei der Anmeldung
// (jeder Name, jedes Emoji und jede Farbe nur einmal). Die anderen sehen einen Tag lang
// in der Lobby „🦊 Max heißt jetzt 🐺 Maxi“.
// ---------------------------------------------------------------------
export async function editProfile() {
  await loadPlayers().catch(() => {});
  const me = S.me;
  const others = livePlayers().filter((p) => p.id !== me.id);
  const usedName = new Set(others.map((p) => p.name.toLowerCase()));
  const usedEmoji = new Set(others.map((p) => p.emoji));
  const usedColor = new Set(others.map((p) => p.color.toUpperCase()));
  let color = me.color.toUpperCase();

  const nameIn = h('input', { class: 'input', maxlength: 16, value: me.name, autocomplete: 'off' });
  const emojiIn = h('input', { class: 'input emoji-input', maxlength: 16, value: me.emoji, autocomplete: 'off' });
  const emojiHint = h('p', { class: 'hint' });
  const err = h('p', { class: 'error' });
  const preview = h('div', { class: 'preview' });
  const update = () => {
    const e = emojiIn.value.trim();
    preview.replaceChildren(h('span', { class: 'emoji' }, isSingleEmoji(e) ? e : '❔'),
      h('span', { class: 'name', style: { color } }, nameIn.value.trim() || me.name));
    if (e && !isSingleEmoji(e)) emojiHint.textContent = 'Bitte genau ein Emoji.';
    else if (usedEmoji.has(e)) emojiHint.textContent = 'Dieses Emoji ist schon vergeben.';
    else emojiHint.textContent = 'Tippe ins Feld und wähle ein Emoji aus deiner Tastatur.';
  };
  nameIn.addEventListener('input', update);
  emojiIn.addEventListener('input', update);

  const swatches = h('div', { class: 'colors' }, COLORS.map(([label, tones]) =>
    h('div', { class: 'color-row' },
      h('span', { class: 'color-label' }, label),
      tones.map((c) => {
        const taken = usedColor.has(c.toUpperCase());
        const b = h('button', {
          type: 'button', class: 'swatch' + (taken ? ' taken' : '') + (c.toUpperCase() === color ? ' sel' : ''),
          style: { background: c }, disabled: taken, title: taken ? 'vergeben' : c,
        });
        b.addEventListener('click', () => {
          color = c.toUpperCase();
          swatches.querySelectorAll('.swatch').forEach((x) => x.classList.remove('sel'));
          b.classList.add('sel');
          update();
        });
        return b;
      }))));

  const btn = h('button', { class: 'btn' }, 'Speichern');
  const close = modal(h('div', { class: 'form profile-form' },
    h('h3', { class: 'center' }, '✏️ Profil ändern'),
    preview,
    h('label', {}, 'Name'), nameIn,
    h('label', {}, 'Dein Emoji'), emojiIn, emojiHint,
    h('label', {}, 'Deine Farbe'), swatches,
    err,
    h('div', { class: 'btn-row' }, h('button', { class: 'btn ghost', onclick: () => close() }, 'Abbrechen'), btn),
    h('p', { class: 'hint center' }, 'Änderst du Name oder Emoji, steht einen Tag lang in der Lobby, wie du vorher geheißen hast.')));
  update();

  btn.addEventListener('click', async () => {
    err.textContent = '';
    const name = nameIn.value.trim(), emoji = emojiIn.value.trim();
    if (name.length < 2) return (err.textContent = 'Der Name muss mindestens 2 Zeichen haben.');
    if (usedName.has(name.toLowerCase())) return (err.textContent = 'Diesen Namen gibt es schon.');
    if (!isSingleEmoji(emoji)) return (err.textContent = 'Bitte wähle genau ein Emoji.');
    if (usedEmoji.has(emoji)) return (err.textContent = 'Dieses Emoji hat schon jemand.');
    if (name === me.name && emoji === me.emoji && color === me.color.toUpperCase()) { close(); return; }
    btn.disabled = true;
    try {
      await rpc('update_profile', { p_token: S.token, p_name: name, p_emoji: emoji, p_color: color });
      await Promise.all([loadPlayers(), loadRenames().catch(() => {})]);
      close();
      toast('Dein Profil ist geändert ✓');
      renderMain();
    } catch (e) {
      err.textContent = errorText(e);
      btn.disabled = false;
    }
  });
}

// ---------------------------------------------------------------------
// PIN ändern
// ---------------------------------------------------------------------
export function changePin() {
  const field = (ph) => h('input', { class: 'input pin-input', type: 'password', inputmode: 'numeric', maxlength: 4, placeholder: ph, autocomplete: 'off' });
  const oldIn = field('••••'), new1 = field('••••'), new2 = field('••••');
  const err = h('p', { class: 'error' });
  const btn = h('button', { class: 'btn' }, 'Ändern');
  let close = null;
  btn.addEventListener('click', async () => {
    err.textContent = '';
    if (!/^\d{4}$/.test(oldIn.value)) return (err.textContent = 'Bitte deine alte PIN eingeben.');
    if (!/^\d{4}$/.test(new1.value)) return (err.textContent = 'Die neue PIN muss aus 4 Ziffern bestehen.');
    if (new1.value !== new2.value) return (err.textContent = 'Die beiden neuen PINs stimmen nicht überein.');
    btn.disabled = true;
    try {
      const res = await rpc('change_pin', { p_token: S.token, p_old: oldIn.value, p_new: new1.value });
      if (res && res.error) {
        err.textContent = res.error === 'wrong_pin' ? 'Die alte PIN stimmt nicht.' : errorText(res.error);
        oldIn.value = '';
      } else {
        close();
        toast('Deine PIN ist geändert ✓');
        return;
      }
    } catch (e) { err.textContent = errorText(e); }
    btn.disabled = false;
  });
  close = modal(h('div', { class: 'form' },
    h('h3', { class: 'center' }, '🔑 PIN ändern'),
    h('label', {}, 'Alte PIN'), oldIn,
    h('label', {}, 'Neue PIN (4 Ziffern)'), new1,
    h('label', {}, 'Neue PIN wiederholen'), new2,
    err,
    h('div', { class: 'btn-row' }, h('button', { class: 'btn ghost', onclick: () => close() }, 'Abbrechen'), btn),
    h('p', { class: 'hint center' }, 'Auf deinen anderen Handys musst du dich danach neu anmelden.')));
  setTimeout(() => oldIn.focus(), 50);
}

// Tabelle: Season · Ewig · Archiv – dazu Season-Banner, Siegerehrung, Rückblick und Season-Start
import { GAMES } from './config.js';
import { h, add, modal, nameTag, errorText, ts, segmented, fmtDate, lastDay, leftText, hasCrown, plural, beerIcon, raceSecs } from './ui.js';
import { S, sb, seasonByNum, focusSeason, isBeta, loadShop, tierOf } from './core.js';
import { placeOf } from './profile.js';
import { hiddenTime } from './rules-data.js';

const MEDAL = ['🥇', '🥈', '🥉'];
let view = 'season';

// Sortierung wie überall: Punkte, mehr Siege, weniger Spiele, Name
const order = (a, b) => b.points - a.points || b.wins - a.wins || a.games - b.games || a.name.localeCompare(b.name);

// rows aus season_board oder leaderboard (dort mit bonus = Extrapunkte für Season-Plätze, schon in points enthalten)
export function boardTable(rows) {
  const sorted = [...rows].sort(order);
  return h('table', { class: 'board-table' },
    h('thead', {}, h('tr', {}, ['#', 'Spieler', 'Sp', 'S', 'U', 'N', 'Pkt'].map((x) => h('th', {}, x)))),
    h('tbody', {}, sorted.map((r) => {
      const place = placeOf(sorted, r.id);
      return h('tr', { class: r.id === S.me.id ? 'mine' : '' },
        h('td', { class: 'rank' }, (r.points > 0 && MEDAL[place - 1]) || `${place}.`),
        h('td', {}, nameTag(S.players.get(r.id) || r, { link: true })),
        h('td', {}, r.games),
        h('td', { class: 'c-win' }, r.wins), h('td', { class: 'c-draw' }, r.draws), h('td', { class: 'c-loss' }, r.losses),
        h('td', { class: 'pts' }, r.points, r.bonus > 0 ? h('small', { class: 'pts-bonus', title: 'Extrapunkte für Season-Plätze' }, `🏆+${r.bonus}`) : null));
    })));
}

export async function renderTable(el) {
  const box = h('div', {});
  const draw = async () => {
    box.innerHTML = '';
    box.append(h('p', { class: 'muted' }, 'Lade…'));
    try {
      if (view === 'season') await drawSeason(box);
      else if (view === 'all') await drawAll(box);
      else await drawArchive(box);
    } catch (e) {
      box.innerHTML = '';
      box.append(h('p', { class: 'error' }, errorText(e)));
    }
  };
  el.append(h('h2', {}, 'Tabelle'),
    segmented([['season', 'Season'], ['all', 'Ewig'], ['archive', 'Archiv']], view, (v) => { view = v; draw(); }),
    box);
  draw();
}

async function drawSeason(box) {
  const s = focusSeason();
  if (!s) { box.innerHTML = ''; box.append(h('p', { class: 'muted' }, 'Noch keine Season.')); return; }
  const { data, error } = await sb.from('season_board').select('*').eq('season', s.num);
  if (error) throw error;
  if (!S.items.length) await loadShop().catch(() => {});
  box.innerHTML = '';
  add(box, seasonBanner(s), boardTable(data || []),
    h('p', { class: 'hint' }, 'Sieg 3 · Unentschieden 1 · Niederlage 0. Freundschaftsspiele zählen nicht.'),
    s.closed_at && s.num >= 1
      ? h('p', { class: 'hint' }, 'Bis die nächste Season startet, zählen Spiele nur für die ewige Tabelle und fürs Bier.')
      : null);
}

async function drawAll(box) {
  const { data, error } = await sb.from('leaderboard').select('*');
  if (error) throw error;
  box.innerHTML = '';
  box.append(
    h('p', { class: 'muted small' }, isBeta() ? 'Alle Spiele seit dem Start (Beta).' : 'Alle Spiele seit Season 1 – über alle Seasons hinweg.'),
    boardTable(data || []),
    h('p', { class: 'hint' }, 'Sieg 3 · Unentschieden 1 · Niederlage 0. Freundschaftsspiele zählen nicht.'),
    h('p', { class: 'hint' }, '🏆 Extrapunkte für Season-Plätze: Platz 1 +15, Platz 2 +10, Platz 3 +5 – sind in den Punkten schon drin.'));
}

async function drawArchive(box) {
  const done = S.seasons.filter((s) => s.closed_at).sort((a, b) => b.num - a.num);
  box.innerHTML = '';
  if (!done.length) {
    box.append(h('p', { class: 'muted' }, 'Noch keine beendete Season. Hier landen später die Endstände.'));
    return;
  }
  const { data: tro } = await sb.from('trophies').select('*');
  if (!S.items.length) await loadShop().catch(() => {});
  for (const s of done) {
    const mine = (tro || []).filter((t) => t.season === s.num).sort((a, b) => a.place - b.place);
    const tableBox = h('div', { hidden: true });
    const card = h('div', { class: 'archive-card', style: { borderColor: s.color || 'var(--line)' } },
      h('div', { class: 'archive-head' },
        h('b', { style: { color: s.color || 'inherit' } }, s.num === 0 ? 'Season 0 · Beta' : `Season ${s.num} · ${s.name}`),
        h('span', { class: 'muted small' }, `${fmtDate(s.starts_at)} – ${fmtDate(s.closed_at)}`)),
      s.motto ? h('p', { class: 'muted small archive-motto' }, s.motto) : null,
      mine.length
        ? h('div', { class: 'archive-podium' }, mine.map((t) =>
            h('span', { class: 'archive-place' }, MEDAL[t.place - 1] || '🏅', ' ', nameTag(S.players.get(t.player_id), { link: true }))))
        : h('p', { class: 'muted small' }, s.trophies ? 'Keine Pokale vergeben.' : 'Beta – ohne Pokale.'),
      h('div', { class: 'archive-actions' },
        h('button', {
          class: 'btn ghost small', onclick: async (e) => {
            const b = e.currentTarget;
            if (!tableBox.hidden) { tableBox.hidden = true; b.textContent = 'Endstand'; return; }
            b.textContent = 'Zuklappen';
            tableBox.hidden = false;
            if (!tableBox.childNodes.length) {
              tableBox.append(h('p', { class: 'muted small' }, 'Lade…'));
              const { data } = await sb.from('season_board').select('*').eq('season', s.num);
              tableBox.innerHTML = '';
              tableBox.append(boardTable(data || []));
            }
          },
        }, 'Endstand'),
        s.recap ? h('button', { class: 'btn ghost small', onclick: () => showRecap(s) }, 'Rückblick') : null,
        s.trophies ? h('button', { class: 'btn ghost small', onclick: () => showCeremony(s) }, 'Siegerehrung') : null),
      tableBox);
    box.append(card);
  }
}

// ---------------------------------------------------------------------
// Season-Banner (oben in der Season-Tabelle)
// ---------------------------------------------------------------------
const prizeOf = (s) => S.items.find((i) => i.id === s.prize_item) || null;

export function seasonBanner(s) {
  const color = s.color || '#ffffff';
  const timer = h('span', { class: 'banner-left' });
  const tickLeft = () => {
    const left = ts(s.ends_at) - (Date.now() + S.timeOffset);
    timer.textContent = left > 0 ? `⏳ noch ${leftText(left)}` : '⏳ endet gerade …';
  };
  const prize = prizeOf(s);
  const el = h('div', { class: 'season-banner', style: { borderColor: color } },
    h('div', { class: 'banner-top' },
      h('span', { class: 'banner-kicker', style: { color } }, s.num === 0 ? 'Season 0 · Beta' : `Season ${s.num}`),
      !s.closed_at && s.ends_at ? timer : null),
    h('div', { class: 'banner-name' }, s.num === 0 ? 'Die Early Birds' : s.name),
    s.motto && s.num !== 0 ? h('p', { class: 'banner-motto' }, `„${s.motto}“`) : null,
    s.num === 0
      ? h('p', { class: 'banner-info' }, 'Die Testphase. Sie läuft, bis Season 1 startet – dann fangen alle bei 0 an.')
      : s.closed_at
        ? h('p', { class: 'banner-info' }, `Beendet am ${lastDay(s.ends_at) || fmtDate(s.closed_at)}.`)
        : h('p', { class: 'banner-info' }, `Endet am ${lastDay(s.ends_at)} um Mitternacht.`),
    prize && s.num >= 1
      ? h('p', { class: 'banner-prize' }, s.closed_at && s.champion
          ? ['Sieger-Emoji ', h('span', { class: 'prize-emoji' }, prize.emoji), ' für ', nameTag(S.players.get(s.champion), { link: true })]
          : ['Zu gewinnen: ', h('span', { class: 'prize-emoji' }, prize.emoji), h('span', { class: 'muted small' }, ' – nur für Platz 1')])
      : null,
    s.closed_at && s.trophies
      ? h('div', { class: 'btn-row' },
          h('button', { class: 'btn ghost small', onclick: () => showCeremony(s) }, 'Siegerehrung'),
          s.recap ? h('button', { class: 'btn ghost small', onclick: () => showRecap(s) }, 'Rückblick') : null)
      : null);
  if (!s.closed_at && s.ends_at) {
    tickLeft();
    const iv = setInterval(() => { if (!el.isConnected) clearInterval(iv); else tickLeft(); }, 30000);
  }
  return el;
}

// ---------------------------------------------------------------------
// Siegerehrung, Rückblick, Season-Start
// ---------------------------------------------------------------------
export async function showCeremony(s, onClose) {
  const { data } = await sb.from('trophies').select('*').eq('season', s.num);
  if (!S.items.length) await loadShop().catch(() => {});
  const tro = data || [];
  const at = (place) => tro.filter((t) => t.place === place);
  const step = (place, cls) => h('div', { class: 'podium-col ' + cls },
    h('div', { class: 'podium-people' }, at(place).map((t) => {
      const p = S.players.get(t.player_id);
      return h('div', { class: 'podium-person' },
        h('span', { class: 'podium-emoji' }, p ? p.emoji : '❔'),
        h('span', { class: 'podium-name', style: { color: p ? p.color : '#fff' } }, p ? p.name : '?'),
        h('span', { class: 'muted small' }, `${t.points} Pkt`));
    })),
    h('div', { class: 'podium-step' }, MEDAL[place - 1]));
  const mineT = tro.find((t) => t.player_id === S.me.id);
  const prize = prizeOf(s);
  const champ = s.champion ? S.players.get(s.champion) : null;
  const close = modal(h('div', { class: 'ceremony center' },
    h('p', { class: 'ceremony-kicker', style: { color: s.color || '#fff' } }, `Season ${s.num} · ${s.name}`),
    h('h2', {}, '🏆 Siegerehrung'),
    tro.length
      ? h('div', { class: 'podium' }, [[2, 'second'], [1, 'first'], [3, 'third']].filter(([pl]) => at(pl).length).map(([pl, c]) => step(pl, c)))
      : h('p', { class: 'muted' }, 'In dieser Season hat niemand Punkte geholt.'),
    champ ? h('p', {}, '👑 ', nameTag(champ), ' trägt die Krone bis zur nächsten Siegerehrung.') : null,
    prize && champ ? h('p', {}, h('span', { class: 'prize-emoji' }, prize.emoji), ' gehört jetzt ', nameTag(champ), ' – ganz exklusiv.') : null,
    mineT ? h('p', { class: 'ok' }, `Du bist auf Platz ${mineT.place}! +${{ 1: 5, 2: 3, 3: 1 }[mineT.place] || 0} Bier `, beerIcon(),
      ` und +${{ 1: 15, 2: 10, 3: 5 }[mineT.place] || 0} Punkte in der ewigen Tabelle`) : null,
    h('p', { class: 'hint' }, 'Platz 1 bis 3 bekommen Pokale fürs Profil, Bier (+5, +3, +1) und Extrapunkte für die ewige Tabelle (+15, +10, +5) – wer mindestens 1 Punkt hat.'),
    h('div', { class: 'btn-row' },
      s.recap ? h('button', { class: 'btn ghost', onclick: () => { close(); showRecap(s, onClose); } }, 'Rückblick') : null,
      h('button', { class: 'btn', onclick: () => close() }, 'Schließen'))),
  { onClose });
}

export function showRecap(s, onClose) {
  const r = s.recap || {};
  const who = (x) => (x && x.p ? nameTag(S.players.get(x.p) || null) : null);
  const g = (id) => GAMES.find((x) => x.id === id);
  const secs = raceSecs;
  const lines = [
    ['🎮', 'Gespielt', `${r.games || 0} ${r.games === 1 ? 'Spiel' : 'Spiele'}`],
    r.most ? ['🏃', 'Dauerbrenner', [who(r.most), ` – ${plural(r.most.n, 'Spiel', 'Spiele')}`]] : null,
    r.fav && g(r.fav.g) ? ['❤️', 'Lieblingsspiel', `${g(r.fav.g).icon} ${g(r.fav.g).name} (${r.fav.n}×)`] : null,
    r.streak && r.streak.n >= 2 ? ['🔥', 'Längste Siegesserie', [who(r.streak), ` – ${r.streak.n} Siege am Stück`]] : null,
    r.emojis ? ['😀', 'Emoji-König', [who(r.emojis), ` – ${plural(r.emojis.n, 'Emoji', 'Emojis')} geschickt`]] : null,
    r.quiz ? ['🧠', 'Quiz-Ass', [who(r.quiz), ` – ${r.quiz.n} von 7 richtig`]] : null,
    r.jump ? ['🦘', 'Schnellstes Hüpf-Rennen', [who(r.jump), ` – ${secs(r.jump.n)}`]] : null,
    r.hide ? ['🫣', 'Längstes Versteck', [who(r.hide), ` – ${hiddenTime(r.hide.n)}`]] : null,
  ].filter(Boolean);
  const close = modal(h('div', { class: 'recap' },
    h('p', { class: 'ceremony-kicker center', style: { color: s.color || '#fff' } }, s.num === 0 ? 'Season 0 · Beta' : `Season ${s.num} · ${s.name}`),
    h('h2', { class: 'center' }, 'Rückblick'),
    h('ul', { class: 'list' }, lines.map(([icon, label, val]) =>
      h('li', { class: 'row recap-row' }, h('span', { class: 'recap-icon' }, icon),
        h('div', {}, h('div', { class: 'muted small' }, label), h('div', { class: 'recap-val' }, val))))),
    h('button', { class: 'btn', onclick: () => close() }, 'Schließen')),
  { onClose });
}

function showSeasonStart(s, onClose) {
  const prize = prizeOf(s);
  const items = S.items.filter((i) => i.kind === 'season' && i.season === s.num && i.active);
  const close = modal(h('div', { class: 'season-start center' },
    h('p', { class: 'ceremony-kicker', style: { color: s.color || '#fff' } }, `Season ${s.num}`),
    h('h2', { style: { color: s.color || '#fff' } }, s.name),
    s.motto ? h('p', { class: 'banner-motto' }, `„${s.motto}“`) : null,
    h('p', {}, `Läuft bis ${lastDay(s.ends_at)} (Mitternacht).`),
    prize ? h('p', {}, 'Zu gewinnen: ', h('span', { class: 'prize-emoji' }, prize.emoji), h('span', { class: 'muted small' }, ' – nur für Platz 1')) : null,
    items.length ? h('p', {}, 'Neu im Shop, nur in dieser Season: ', items.map((i) => h('span', { class: `emo-chip t${tierOf(i)}` }, i.emoji))) : null,
    s.num === 1
      ? h('div', { class: 'notice' },
          h('p', {}, 'Die Beta ist vorbei – ihr Endstand steht im Archiv.'),
          h('p', {}, 'Jetzt fangen alle bei 0 an: Season-Tabelle, ewige Tabelle und Bier. Dafür gibt’s 3 Bier Startgeschenk. Deine gekauften Emojis bleiben dir.'))
      : h('p', { class: 'muted small' }, 'Die Season-Tabelle fängt bei 0 an. Ewige Tabelle, Bier und Emojis bleiben.'),
    h('button', { class: 'btn', onclick: () => close() }, 'Los geht’s!')),
  { onClose });
}

// Einmal pro Handy: Siegerehrung nach dem Season-Ende, danach Hinweis auf die neue Season.
// Ergebnis: true = gerade wird etwas gezeigt (dann wartet die Ankündigung)
let eventsBusy = false;
const seenKey = (kind, num) => `sc_seen_${kind}_${num}`;
function seen(kind, num) { try { return localStorage.getItem(seenKey(kind, num)) === '1'; } catch { return true; } }
function markSeen(kind, num) { try { localStorage.setItem(seenKey(kind, num), '1'); } catch { /* egal */ } }

export async function checkSeasonEvents() {
  if (eventsBusy) return true;
  if (!S.me || S.inMatch || S.practice || document.querySelector('.modal-back')) return false;
  let joined = 0;
  try { joined = Number(localStorage.getItem('sc_joined')) || 0; } catch { /* egal */ }
  const now = Date.now() + S.timeOffset;
  const fresh = (v) => { const t = ts(v); return now - t < 14 * 86400000 && t > joined; };

  const cer = [...S.seasons].reverse().find((s) => s.closed_at && s.trophies);
  if (cer && fresh(cer.closed_at) && !seen('ceremony', cer.num)) {
    markSeen('ceremony', cer.num);
    eventsBusy = true;
    try { await showCeremony(cer, () => { eventsBusy = false; setTimeout(checkSeasonEvents, 300); }); }
    catch (e) { eventsBusy = false; }
    return true;
  }
  const cur = seasonByNum(S.seasonNum);
  if (cur && cur.num >= 1 && fresh(cur.starts_at) && !seen('start', cur.num)) {
    markSeen('start', cur.num);
    if (!S.items.length) await loadShop().catch(() => {});
    eventsBusy = true;
    showSeasonStart(cur, () => { eventsBusy = false; });
    return true;
  }
  return false;
}

// Spielregeln-Tab: allgemeine Regeln, pro Spiel Regeln, Tutorial, Rekorde, King und „Spielen“
import { GAMES } from './config.js';
import { h, add, modal, nameTag, errorText } from './ui.js';
import { S, sb, isBeta } from './core.js';
import { GENERAL, RULES, COMMON_RECORDS } from './rules-data.js';
import { ART } from './tutorial-art.js';
import { openPage, challengeDialog } from './app.js';
import { startPractice } from './practice.js';
import { earnBox } from './shop.js';

// King = die meisten Punkte in diesem Spiel (bei Gleichstand: mehr Siege, dann weniger Spiele)
async function loadKings() {
  const { data, error } = await sb.from('game_board').select('*');
  if (error) throw error;
  const best = new Map();
  for (const r of data || []) {
    if (!r.points) continue;
    const b = best.get(r.game);
    if (!b || r.points > b.points || (r.points === b.points && (r.wins > b.wins || (r.wins === b.wins && r.games < b.games)))) best.set(r.game, r);
  }
  return best;
}

export function renderRules(el) {
  const kingEls = new Map();
  el.append(h('h2', {}, 'Spielregeln'),
    h('div', { class: 'rule-cards' }, GAMES.filter((g) => g.ready && RULES[g.id]).map((g) => {
      const king = h('span', { class: 'rule-king muted small' });
      kingEls.set(g.id, king);
      return h('button', { class: 'rule-card', type: 'button', onclick: () => openPage({ kind: 'game', game: g.id }) },
        h('span', { class: 'rule-icon' }, g.icon),
        h('span', { class: 'rule-main' }, h('b', {}, g.name), king),
        h('span', { class: 'rule-arrow' }, '›'));
    })),
    h('h3', {}, 'Für alle Spiele'),
    h('ul', { class: 'rule-list' }, GENERAL.map((t) => h('li', {}, t))),
    h('h3', {}, 'So verdienst du Bier'),
    h('p', { class: 'muted small' }, 'Mit Bier bezahlst du im Shop deine Emojis.'),
    earnBox());
  loadKings().then((map) => {
    for (const [game, k] of map) {
      const box = kingEls.get(game);
      const p = S.players.get(k.id);
      if (box && p) box.replaceChildren('👑 ', nameTag(p), ` · ${k.points} Pkt`);
    }
  }).catch(() => {});
}

export async function renderGamePage(el, gameId) {
  const g = GAMES.find((x) => x.id === gameId);
  const R = RULES[gameId];
  if (!g || !R) { el.append(h('p', { class: 'muted' }, 'Dieses Spiel gibt es nicht.')); return; }
  const kingBox = h('div', {}, h('p', { class: 'muted' }, 'Lade…'));
  const recBox = h('div', {});
  add(el,
    h('div', { class: 'game-head' }, h('span', { class: 'game-head-icon' }, g.icon), h('h2', {}, g.name)),
    h('div', { class: 'btn-row' },
      h('button', { class: 'btn', onclick: () => challengeDialog({ game: gameId }) }, 'Spielen'),
      h('button', { class: 'btn ghost', onclick: () => showTutorial(gameId) }, 'Tutorial')),
    R.practice ? h('button', { class: 'btn ghost practice-btn', onclick: () => startPractice() }, `${g.icon} Alleine üben – zählt nicht`) : null,
    h('h3', {}, 'So geht’s'),
    h('ul', { class: 'rule-list' }, R.rules.map((t) => h('li', {}, t))),
    h('h3', {}, 'King 👑'), kingBox,
    h('h3', {}, 'Rekorde'), recBox,
    h('p', { class: 'hint' }, `${isBeta() ? 'Seit dem Start (Beta)' : 'Seit Season 1'}, nur Wertungsspiele – beim Dauerbrenner zählt jedes Spiel. Bei Gleichstand zählt, wer es zuerst geschafft hat.`));

  try {
    const [{ data: recs, error }, kings] = await Promise.all([
      sb.from('game_records').select('*').eq('game', gameId),
      loadKings(),
    ]);
    if (error) throw error;
    if (!el.isConnected) return;
    const k = kings.get(gameId);
    kingBox.innerHTML = '';
    kingBox.append(k && S.players.get(k.id)
      ? h('div', { class: 'king' }, nameTag(S.players.get(k.id), { link: true }),
          h('span', { class: 'muted small' }, ` ${k.points} Punkte · ${k.wins} ${k.wins === 1 ? 'Sieg' : 'Siege'}`))
      : h('p', { class: 'muted' }, 'Noch kein King – hol dir die Krone!'));

    const defs = { ...(R.records || {}), ...COMMON_RECORDS };
    const order = ['fast', 'best', 'streak', 'plays'];
    const rows = order.filter((kind) => defs[kind]).map((kind) => {
      const [icon, label, fmt] = defs[kind];
      const r = (recs || []).find((x) => x.kind === kind);
      const p = r ? S.players.get(r.pid) : null;
      return h('li', { class: 'row record' },
        h('span', { class: 'record-icon' }, icon),
        h('div', { class: 'record-main' }, h('div', { class: 'muted small' }, label),
          r && p ? h('div', {}, nameTag(p, { link: true })) : h('div', { class: 'muted' }, 'noch frei')),
        h('span', { class: 'spacer' }),
        r && p ? h('b', { class: 'record-val' }, fmt(Number(r.value))) : null);
    });
    recBox.append(h('ul', { class: 'list' }, rows));
  } catch (e) {
    kingBox.innerHTML = '';
    kingBox.append(h('p', { class: 'error' }, errorText(e)));
  }
}

// ---------------------------------------------------------------------
// Tutorial (3–4 Bilder). before = vor der ersten Herausforderung (dann mit „Herausfordern“)
// Ergebnis: true = weiter zur Herausforderung, false = abgebrochen
// ---------------------------------------------------------------------
const tutKey = (game) => `sc_tut_${game}`;
function markSeen(game) { try { localStorage.setItem(tutKey(game), '1'); } catch { /* egal */ } }
function seenTut(game) { try { return localStorage.getItem(tutKey(game)) === '1'; } catch { return true; } }

export function showTutorial(gameId, { before = false } = {}) {
  const g = GAMES.find((x) => x.id === gameId);
  const steps = (RULES[gameId] && RULES[gameId].tutorial) || [];
  markSeen(gameId);
  if (!steps.length) return Promise.resolve(true);
  return new Promise((resolve) => {
    let i = 0;
    let result = before; // Überspringen/Schließen: vorher = trotzdem herausfordern
    const pic = h('div', { class: 'tut-pic' });
    const title = h('h3', { class: 'center tut-title' });
    const txt = h('p', { class: 'center tut-text' });
    const dots = h('div', { class: 'tut-dots' });
    const back = h('button', { class: 'btn ghost' }, 'Zurück');
    const next = h('button', { class: 'btn' });
    const close = modal(h('div', { class: 'tutorial' },
      h('div', { class: 'tut-top' },
        h('span', { class: 'muted small' }, `${g.icon} ${g.name}${before ? ' – kurz erklärt' : ''}`),
        h('button', { class: 'link tut-skip', onclick: () => close() }, before ? 'Überspringen ›' : 'Schließen ✕')),
      pic, title, txt, dots,
      h('div', { class: 'btn-row' }, back, next),
      before ? h('button', { class: 'link tut-cancel', onclick: () => { result = false; close(); } }, 'Doch nicht herausfordern') : null),
    { dismissable: !before, onClose: () => resolve(result) });
    const draw = () => {
      const st = steps[i];
      pic.innerHTML = ART[st.art] ? ART[st.art]() : '';
      title.textContent = st.title;
      txt.textContent = st.text;
      dots.replaceChildren(...steps.map((_, k) => h('i', { class: k === i ? 'on' : null })));
      back.style.visibility = i ? 'visible' : 'hidden';
      next.textContent = i < steps.length - 1 ? 'Weiter' : before ? 'Herausfordern' : 'Fertig';
    };
    const go = (d) => { const n = i + d; if (n >= 0 && n < steps.length) { i = n; draw(); } };
    back.addEventListener('click', () => go(-1));
    next.addEventListener('click', () => { if (i < steps.length - 1) go(1); else { result = true; close(); } });
    // Wischen geht auch
    let x0 = null;
    pic.addEventListener('pointerdown', (e) => { x0 = e.clientX; });
    pic.addEventListener('pointerup', (e) => {
      if (x0 == null) return;
      const dx = e.clientX - x0;
      x0 = null;
      if (Math.abs(dx) > 40) go(dx < 0 ? 1 : -1);
    });
    draw();
  });
}

// Vor der ersten Herausforderung in einem Spiel, das man noch nie gespielt hat: Tutorial zeigen
export async function maybeTutorial(gameId) {
  if (!RULES[gameId] || seenTut(gameId)) return true;
  try {
    const me = S.me.id;
    const { data } = await sb.from('matches').select('id').eq('game', gameId).or(`p1.eq.${me},p2.eq.${me}`).limit(1);
    if (data && data.length) { markSeen(gameId); return true; }
  } catch (e) { return true; }
  return showTutorial(gameId, { before: true });
}

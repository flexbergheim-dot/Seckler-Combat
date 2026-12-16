// Shop: Tokens ausgeben für Emojis, die man im Spiel schicken kann
import { h, modal, toast, nameTag, errorText, lastDay, fmtDate } from './ui.js';
import { S, sb, rpc, loadShop, setTokens, seasonByNum, isBeta, tierOf } from './core.js';
import { showReaction } from './emojis.js';
import { renderMain } from './app.js';

// So bekommt man Tokens (muss zur Datenbank passen: private.sync_tokens, close_season, register)
export const EARN = [
  ['🎁', 'Startgeschenk', '3 🪙'],
  ['🏆', 'Alle 5 Siege in Wertungsspielen', '+1 🪙'],
  ['🔥', '3 Siege am Stück (6 am Stück noch mal usw.)', '+1 🪙'],
  ['🫂', 'Trostpreis: alle 10 Niederlagen', '+1 🪙'],
  ['🥇', 'Season-Ende: Platz 1 · 2 · 3', '+5 · +3 · +1 🪙'],
];

const LEDGER = {
  starter: 'Startgeschenk',
  wins: 'Siege-Bonus (alle 5 Siege)',
  streak: 'Serien-Bonus (je 3 am Stück)',
  losses: 'Trostpreis (alle 10 Niederlagen)',
  place: 'Season-Platz',
  buy: 'Emoji gekauft',
  reset: 'Neustart mit Season 1',
  egg: 'Easter Egg gefunden 🥚',
};

export async function renderShop(el) {
  el.append(h('h2', {}, 'Shop'));
  const box = h('div', {}, h('p', { class: 'muted' }, 'Lade…'));
  el.append(box);
  try { await loadShop(); } catch (e) {
    box.innerHTML = '';
    box.append(h('p', { class: 'error' }, errorText(e)));
    return;
  }
  if (!el.isConnected) return;
  box.innerHTML = '';

  const cur = S.seasonNum;           // laufende Season (0 = Beta, null = gerade keine)
  const beta = isBeta();
  const owned = (it) => S.ownedIds.has(it.id);
  const seasonItems = S.items.filter((i) => i.kind === 'season' && i.active && i.season === cur && cur != null);
  const shopItems = S.items.filter((i) => i.kind === 'shop' && i.active);
  const prize = cur != null && cur >= 1 ? S.items.find((i) => i.id === (seasonByNum(cur) || {}).prize_item) : null;
  const gone = S.items.filter((i) => (i.kind === 'season' && i.season !== cur) || (i.kind === 'prize' && i !== prize))
    .filter((i) => i.active || i.kind === 'prize')
    .sort((a, b) => (a.season ?? 0) - (b.season ?? 0) || a.sort - b.sort || a.id - b.id);

  // Kontostand
  box.append(h('div', { class: 'wallet' },
    h('span', { class: 'wallet-coin' }, '🪙'),
    h('div', { class: 'wallet-text' }, h('b', { class: 'token-num wallet-num' }, S.tokens ?? '–'), h('span', {}, ' Tokens')),
    h('button', { class: 'btn ghost small', onclick: () => showLedger() }, 'Verlauf')));

  // Season-Emojis (in der Beta: Beta-Emojis)
  if (seasonItems.length) {
    const s = seasonByNum(cur);
    box.append(h('h3', {}, cur === 0 ? '🐣 Beta-Emojis' : `🏁 Season ${cur}`),
      h('p', { class: 'hint' }, cur === 0
        ? 'Nur für die Early Birds: gibt es nur in der Beta (Season 0) – danach ausverkauft.'
        : `Nur in dieser Season zu kaufen (bis ${lastDay(s && s.ends_at)}), danach ausverkauft.`),
      grid(seasonItems.map((it) => card(it, owned(it) ? 'owned' : 'buy'))));
  }

  // Für immer im Shop
  if (shopItems.length) {
    box.append(h('h3', {}, '♾️ Für immer im Shop'),
      h('p', { class: 'hint' }, beta ? 'Ab Season 1 zu kaufen – hier schon mal zum Angucken.' : 'Kann man jederzeit kaufen.'),
      grid(shopItems.map((it) => card(it, owned(it) ? 'owned' : beta ? 'later' : 'buy'))));
  }

  // Sieger-Emoji der laufenden Season
  if (prize) {
    box.append(h('h3', {}, '👑 Zu gewinnen'),
      h('p', { class: 'hint' }, `Kann man nicht kaufen: Platz 1 von Season ${cur} bekommt es – nur wer gewinnt, darf es benutzen.`),
      grid([card(prize, 'prize')]));
  }

  // Ausverkauft
  if (gone.length) {
    box.append(h('h3', {}, '🔒 Ausverkauft'),
      grid(gone.map((it) => card(it, owned(it) ? 'owned' : 'gone'))));
  }

  // Wie funktioniert's
  box.append(h('h3', {}, 'So bekommst du Tokens'),
    h('ul', { class: 'list earn-list' }, EARN.map(([icon, text, val]) =>
      h('li', { class: 'row' }, h('span', { class: 'earn-icon' }, icon), h('span', {}, text), h('span', { class: 'spacer' }), h('b', {}, val)))),
    h('p', { class: 'hint' }, 'Freundschaftsspiele zählen nicht. Gekaufte Emojis gehören dir für immer – auch in den nächsten Seasons.'),
    h('h3', {}, 'Emojis im Spiel'),
    h('p', { class: 'hint' }, 'Im Spiel unten auf 😀 tippen: dein Emoji erscheint groß bei euch beiden. Pro Spiel 3 Stück, dazu 1 mit der Einladung und 1 nach dem Spiel. Je teurer, desto größer – ab 5 🪙 mit Emoji-Regen.'));
}

function grid(cards) {
  return h('div', { class: 'shop-grid' }, cards);
}

// state: buy | owned | later | gone | prize
function card(it, state) {
  const sub = {
    owned: '✓ Gehört dir',
    later: 'ab Season 1',
    gone: it.kind === 'prize' ? prizeText(it) : `nur Season ${it.season}`,
    prize: 'nur für Platz 1',
  }[state];
  const c = h('button', {
    class: `shop-card t${tierOf(it)} ${state}`, type: 'button',
    onclick: () => (state === 'buy' ? buy(it) : showReaction({ emoji: it.emoji, tier: tierOf(it) })),
  },
  h('span', { class: 'shop-emoji' }, it.emoji),
  it.kind === 'prize' ? h('span', { class: 'shop-price' }, '🏆') : h('span', { class: 'shop-price' }, `${it.price} 🪙`),
  sub ? h('span', { class: 'shop-sub' }, sub) : h('span', { class: 'shop-sub buy-label' }, 'Kaufen'));
  return c;
}

function prizeText(it) {
  const s = seasonByNum(it.season);
  const champ = s && s.champion ? S.players.get(s.champion) : null;
  return champ ? `Sieger S${it.season}: ${champ.name}` : `Sieger Season ${it.season}`;
}

function buy(it) {
  const enough = (S.tokens ?? 0) >= it.price;
  const btn = h('button', { class: 'btn', disabled: !enough }, 'Kaufen');
  const err = h('p', { class: 'error' });
  const close = modal(h('div', { class: 'center buy' },
    h('p', { class: 'buy-emoji' }, it.emoji),
    h('h3', {}, `Für ${it.price} 🪙 kaufen?`),
    h('p', { class: 'muted small' }, `Du hast ${S.tokens ?? 0} 🪙.` + (enough ? '' : ' Das reicht leider noch nicht.')),
    h('button', { class: 'link', onclick: () => showReaction({ emoji: it.emoji, tier: tierOf(it), from: S.me }) }, 'So sieht es im Spiel aus'),
    err,
    h('div', { class: 'btn-row' }, h('button', { class: 'btn ghost', onclick: () => close() }, 'Abbrechen'), btn)));
  btn.addEventListener('click', async () => {
    btn.disabled = true;
    try {
      const res = await rpc('buy_item', { p_token: S.token, p_item: it.id });
      setTokens(res.tokens);
      await loadShop().catch(() => {});
      close();
      showReaction({ emoji: it.emoji, tier: tierOf(it), from: S.me });
      toast(`${it.emoji} gehört jetzt dir!`);
      if (S.tab === 'shop' && !S.pages.length) renderMain();
    } catch (e) {
      err.textContent = errorText(e);
      btn.disabled = false;
    }
  });
}

async function showLedger() {
  const list = h('div', {}, h('p', { class: 'muted' }, 'Lade…'));
  const close = modal(h('div', {},
    h('h3', { class: 'center' }, '🪙 Token-Verlauf'),
    list,
    h('button', { class: 'btn', onclick: () => close() }, 'Schließen')));
  const { data, error } = await sb.from('token_ledger').select('*').eq('player_id', S.me.id)
    .order('id', { ascending: false }).limit(60);
  list.innerHTML = '';
  if (error) { list.append(h('p', { class: 'error' }, errorText(error))); return; }
  if (!data.length) { list.append(h('p', { class: 'muted' }, 'Noch nichts.')); return; }
  const byId = new Map(S.items.map((i) => [i.id, i]));
  list.append(h('ul', { class: 'list ledger' }, data.map((r) => {
    let text = LEDGER[r.kind] || r.kind;
    if (r.kind === 'buy') { const it = byId.get(Number(String(r.ref).split(':')[1])); if (it) text += ' ' + it.emoji; }
    if (r.kind === 'place') text += ` (Season ${String(r.ref).split(':')[1]})`;
    return h('li', { class: 'row' },
      h('span', { class: 'muted small ledger-date' }, fmtDate(r.created_at, false)),
      h('span', {}, text), h('span', { class: 'spacer' }),
      h('b', { class: r.amount >= 0 ? 'c-win' : 'c-loss' }, `${r.amount > 0 ? '+' : ''}${r.amount}`));
  })));
}
